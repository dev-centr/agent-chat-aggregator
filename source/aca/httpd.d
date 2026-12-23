/// Multi-threaded loopback/cloud HTTP/1.1 + SSE server for Agent Chat Aggregator.
module aca.httpd;

import core.sync.mutex : Mutex;
import core.thread : Thread;
import core.time : dur, msecs;
import std.algorithm : canFind, endsWith, startsWith;
import std.array : appender, join, split;
import std.conv : to;
import std.file : exists, isFile, read;
import std.json;
import std.path : absolutePath, buildNormalizedPath, buildPath, extension;
import std.process : environment;
import std.socket;
import std.string : indexOf, splitLines, strip, toLower;
import std.uri : decodeComponent;

import aca.a2ui_gen;
import aca.ingest;
import aca.schema;
import aca.sqlite_dyn;
import aca.stores;
import aca.version_info;

struct ServerConfig
{
	string host = "127.0.0.1";
	ushort port = DEFAULT_HTTP_PORT;
	string staticDir;
	string authTokenEnv;
	bool allowShutdown = true;
}

private struct SseClient
{
	Socket sock;
	bool alive = true;
}

final class EngineState
{
	Mutex mutex;
	SqliteDb db;
	string dbPath;
	ServerConfig config;
	shared bool stopFlag;
	long seq;
	private Mutex sseMutex;
	private SseClient*[] sseClients;

	this(ServerConfig cfg) @trusted
	{
		mutex = new Mutex();
		sseMutex = new Mutex();
		config = cfg;
		dbPath = defaultDbPath();
		db = new SqliteDb(dbPath);
		initSchema(db);
		// Ensure stores.kdl exists
		loadStores();
	}

	void close() @trusted
	{
		synchronized (mutex)
		{
			if (db !is null)
			{
				db.close();
				db = null;
			}
		}
	}

	void broadcastEvent(string kind, string detail = "") @trusted
	{
		string payload;
		synchronized (sseMutex)
		{
			seq++;
			JSONValue ev;
			ev["seq"] = seq;
			ev["type"] = kind;
			ev["detail"] = detail;
			ev["at"] = isoNow();
			payload = "id: " ~ seq.to!string ~ "\nevent: aca\ndata: " ~ ev.toString() ~ "\n\n";

			SseClient*[] kept;
			foreach (c; sseClients)
			{
				if (!c.alive) continue;
				try
				{
					auto sent = c.sock.send(cast(const(void)[]) payload);
					if (sent > 0)
						kept ~= c;
					else
						c.alive = false;
				}
				catch (Exception)
				{
					c.alive = false;
				}
			}
			sseClients = kept;
		}
	}

	void registerSse(Socket sock) @trusted
	{
		auto c = new SseClient();
		c.sock = sock;
		synchronized (sseMutex)
			sseClients ~= c;
		// Block gently until disconnected or stopFlag
		while (!stopFlag && c.alive)
		{
			Thread.sleep(msecs(1500));
			try
			{
				auto sent = sock.send(cast(const(void)[]) ": ping\n\n");
				if (sent <= 0)
					c.alive = false;
			}
			catch (Exception)
			{
				c.alive = false;
			}
		}
		c.alive = false;
	}
}

private string mimeForExt(string ext) @nogc nothrow pure
{
	switch (ext)
	{
		case ".html": return "text/html; charset=utf-8";
		case ".js":
		case ".mjs": return "application/javascript; charset=utf-8";
		case ".css": return "text/css; charset=utf-8";
		case ".json":
		case ".webmanifest": return "application/json; charset=utf-8";
		case ".svg": return "image/svg+xml";
		case ".png": return "image/png";
		case ".ico": return "image/x-icon";
		case ".woff2": return "font/woff2";
		case ".woff": return "font/woff";
		default: return "application/octet-stream";
	}
}

private string[string] parseQueryString(string qs) @trusted
{
	string[string] out_;
	if (!qs.length) return out_;
	foreach (pair; qs.split('&'))
	{
		if (!pair.length) continue;
		auto eq = pair.indexOf('=');
		if (eq < 0)
		{
			out_[decodeSafe(pair)] = "";
		}
		else
		{
			out_[decodeSafe(pair[0 .. eq])] = decodeSafe(pair[eq + 1 .. $]);
		}
	}
	return out_;
}

private string decodeSafe(string s) @trusted
{
	auto ap = appender!string();
	foreach (char c; s) ap.put(c == '+' ? ' ' : c);
	try return decodeComponent(ap.data);
	catch (Exception) return ap.data;
}

private void sendResponse(
	Socket sock,
	int code,
	string statusText,
	string contentType,
	const(ubyte)[] bodyBytes,
) @trusted
{
	auto hdr = "HTTP/1.1 " ~ code.to!string ~ " " ~ statusText ~ "\r\n"
		~ "Content-Type: " ~ contentType ~ "\r\n"
		~ "Content-Length: " ~ bodyBytes.length.to!string ~ "\r\n"
		~ "Access-Control-Allow-Origin: *\r\n"
		~ "Access-Control-Allow-Headers: Content-Type, Authorization, X-ACA-Client\r\n"
		~ "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"
		~ "Cache-Control: no-store\r\n"
		~ "Connection: close\r\n\r\n";
	try
	{
		sock.send(cast(const(void)[]) hdr);
		if (bodyBytes.length)
			sock.send(cast(const(void)[]) bodyBytes);
	}
	catch (Exception)
	{
	}
}

private void sendJson(Socket sock, int code, string statusText, const ref JSONValue j) @trusted
{
	auto bytes = cast(const(ubyte)[]) j.toString();
	sendResponse(sock, code, statusText, "application/json; charset=utf-8", bytes);
}

private void sendError(Socket sock, int code, string msg) @trusted
{
	JSONValue err;
	err["error"] = JSONValue(["message": JSONValue(msg), "code": JSONValue(code)]);
	sendJson(sock, code, code == 404 ? "Not Found" : code == 401 ? "Unauthorized" : "Bad Request", err);
}

private string[] resolveStoreFilter(const ref string[string] q) @trusted
{
	if (auto p = "stores" in q)
	{
		string[] ids;
		foreach (seg; (*p).split(','))
		{
			auto s = seg.strip();
			if (s.length) ids ~= s;
		}
		if (ids.length) return ids;
	}
	return subscribedStoreIds(loadStores());
}

private void safeClose(Socket s) @trusted
{
	if (s is null) return;
	try { s.close(); }
	catch (Exception) {}
}

private void handleRequest(EngineState state, Socket sock) @trusted
{
	scope (exit) safeClose(sock);

	// Read headers + body
	ubyte[8192] buf;
	auto received = appender!(ubyte[])();
	ptrdiff_t headerEnd = -1;
	size_t contentLength = 0;

	sock.setOption(SocketOptionLevel.SOCKET, SocketOption.RCVTIMEO, dur!"seconds"(10));
	while (true)
	{
		auto n = sock.receive(buf[]);
		if (n <= 0) break;
		received.put(buf[0 .. n]);
		auto raw = cast(const(char)[]) received.data;
		if (headerEnd < 0)
		{
			auto idx = raw.indexOf("\r\n\r\n");
			if (idx >= 0)
			{
				headerEnd = idx + 4;
				foreach (line; raw[0 .. idx].splitLines())
				{
					auto lower = line.toLower();
					if (lower.startsWith("content-length:"))
					{
						try contentLength = line["content-length:".length .. $].strip().to!size_t;
						catch (Exception) contentLength = 0;
					}
				}
			}
		}
		if (headerEnd >= 0 && received.data.length >= cast(size_t) headerEnd + contentLength)
			break;
		if (received.data.length > 8 * 1024 * 1024)
			break;
	}

	if (headerEnd < 0)
		return;

	auto rawAll = cast(const(char)[]) received.data;
	auto headLines = rawAll[0 .. headerEnd - 4].splitLines();
	if (headLines.length == 0) return;

	auto reqParts = headLines[0].split(' ');
	if (reqParts.length < 2) return;
	auto method = reqParts[0].idup;
	auto fullTarget = reqParts[1].idup;

	string[string] headers;
	foreach (line; headLines[1 .. $])
	{
		auto colon = line.indexOf(':');
		if (colon > 0)
			headers[line[0 .. colon].strip().toLower().idup] = line[colon + 1 .. $].strip().idup;
	}

	if (method == "OPTIONS")
	{
		sendResponse(sock, 204, "No Content", "text/plain", []);
		return;
	}

	auto qIdx = fullTarget.indexOf('?');
	auto path = qIdx >= 0 ? fullTarget[0 .. qIdx] : fullTarget;
	auto qs = qIdx >= 0 ? fullTarget[qIdx + 1 .. $] : "";
	auto query = parseQueryString(qs);
	auto bodyStr = rawAll.length > cast(size_t) headerEnd ? rawAll[headerEnd .. $].idup : "";

	// Optional auth token check (cloud mode)
	if (path.startsWith("/v1/") && path != "/v1/health" && state.config.authTokenEnv.length)
	{
		auto expected = environment.get(state.config.authTokenEnv, "").strip();
		if (expected.length)
		{
			auto auth = ("authorization" in headers) ? headers["authorization"] : "";
			if (auth != "Bearer " ~ expected)
			{
				sendError(sock, 401, "Missing or invalid Bearer token");
				return;
			}
		}
	}

	// SSE stream
	if (method == "GET" && path == "/v1/events")
	{
		auto sseHdr = "HTTP/1.1 200 OK\r\n"
			~ "Content-Type: text/event-stream\r\n"
			~ "Cache-Control: no-cache\r\n"
			~ "Access-Control-Allow-Origin: *\r\n"
			~ "Connection: keep-alive\r\n\r\n"
			~ ": connected\n\n";
		try sock.send(cast(const(void)[]) sseHdr);
		catch (Exception) return;
		state.registerSse(sock);
		return;
	}

	// Static SPA fallback for non-/v1 routes when staticDir configured
	if (!path.startsWith("/v1/"))
	{
		if (state.config.staticDir.length && exists(state.config.staticDir))
		{
			auto rel = path == "/" ? "index.html" : (path.startsWith("/") ? path[1 .. $] : path);
			auto candidate = buildNormalizedPath(absolutePath(buildPath(state.config.staticDir, rel)));
			auto rootNorm = buildNormalizedPath(absolutePath(state.config.staticDir));
			if (candidate.startsWith(rootNorm) && exists(candidate) && isFile(candidate))
			{
				auto data = cast(const(ubyte)[]) read(candidate);
				sendResponse(sock, 200, "OK", mimeForExt(candidate.extension().toLower()), data);
				return;
			}
			auto fallback = buildPath(state.config.staticDir, "index.html");
			if (exists(fallback))
			{
				auto data = cast(const(ubyte)[]) read(fallback);
				sendResponse(sock, 200, "OK", "text/html; charset=utf-8", data);
				return;
			}
		}
		JSONValue info;
		info["service"] = "agent-chat-aggregator";
		info["version"] = APP_VERSION;
		info["status"] = "ok";
		sendJson(sock, 200, "OK", info);
		return;
	}

	try
	{
		if (method == "GET" && path == "/v1/health")
		{
			JSONValue h;
			h["ok"] = true;
			h["service"] = "agent-chat-aggregator";
			h["version"] = APP_VERSION;
			h["port"] = state.config.port;
			sendJson(sock, 200, "OK", h);
			return;
		}

		if (method == "GET" && path == "/v1/status")
		{
			JSONValue out_;
			synchronized (state.mutex)
			{
				auto stores = loadStores();
				auto ids = subscribedStoreIds(stores);
				out_["ok"] = true;
				out_["version"] = APP_VERSION;
				out_["dbPath"] = state.dbPath;
				out_["storesConfigPath"] = storesConfigPath();
				out_["machine"] = localMachineName();
				out_["analytics"] = computeAnalytics(state.db, ids, 14);
				JSONValue sa = JSONValue.emptyArray;
				foreach (ref s; stores) sa.array ~= storeToJson(s);
				out_["stores"] = sa;
			}
			sendJson(sock, 200, "OK", out_);
			return;
		}

		if (method == "GET" && path == "/v1/stores")
		{
			auto stores = loadStores();
			JSONValue sa = JSONValue.emptyArray;
			foreach (ref s; stores) sa.array ~= storeToJson(s);
			JSONValue out_;
			out_["stores"] = sa;
			out_["configPath"] = storesConfigPath();
			sendJson(sock, 200, "OK", out_);
			return;
		}

		if (method == "POST" && path == "/v1/stores")
		{
			auto j = parseJSON(bodyStr);
			string gs(string k, string def = "") { return (k in j && j[k].type == JSONType.string) ? j[k].str : def; }
			StoreConfig s;
			s.id = normalizeSlug(gs("id"));
			s.label = gs("label", s.id);
			s.level = gs("level", "org");
			s.backend = gs("backend", "folder");
			s.subscribed = ("subscribed" in j && j["subscribed"].type == JSONType.false_) ? false : true;
			s.path = gs("path");
			s.url = gs("url");
			s.folderId = gs("folderId");
			s.tokenEnv = gs("tokenEnv");
			s.tokenFile = gs("tokenFile");
			if (!isValidStoreLevel(s.level) || !isValidStoreBackend(s.backend))
			{
				sendError(sock, 400, "Invalid store level or backend");
				return;
			}
			synchronized (state.mutex)
			{
				auto stores = loadStores();
				bool updated;
				foreach (ref existing; stores)
				{
					if (existing.id == s.id)
					{
						existing = s;
						updated = true;
						break;
					}
				}
				if (!updated) stores ~= s;
				saveStores(stores);
			}
			state.broadcastEvent("stores.changed", s.id);
			JSONValue resp = storeToJson(s);
			sendJson(sock, 200, "OK", resp);
			return;
		}

		if (method == "POST" && path == "/v1/stores/subscribe")
		{
			auto j = parseJSON(bodyStr);
			auto id = ("id" in j && j["id"].type == JSONType.string) ? j["id"].str : "";
			bool sub = !("subscribed" in j && j["subscribed"].type == JSONType.false_);
			synchronized (state.mutex)
			{
				auto stores = loadStores();
				foreach (ref s; stores)
					if (s.id == id)
						s.subscribed = sub;
				saveStores(stores);
			}
			state.broadcastEvent("stores.changed", id);
			JSONValue resp;
			resp["ok"] = true;
			resp["id"] = id;
			resp["subscribed"] = sub;
			sendJson(sock, 200, "OK", resp);
			return;
		}

		if (method == "POST" && path == "/v1/stores/remove")
		{
			auto j = parseJSON(bodyStr);
			auto id = ("id" in j && j["id"].type == JSONType.string) ? j["id"].str : "";
			synchronized (state.mutex)
			{
				StoreConfig[] kept;
				foreach (s; loadStores())
					if (s.id != id)
						kept ~= s;
				if (kept.length == 0) kept = defaultStores();
				saveStores(kept);
			}
			state.broadcastEvent("stores.changed", id);
			JSONValue resp;
			resp["ok"] = true;
			sendJson(sock, 200, "OK", resp);
			return;
		}

		if (method == "POST" && path == "/v1/sync")
		{
			string onlyStore = "";
			if (bodyStr.strip().length)
			{
				auto j = parseJSON(bodyStr);
				if ("storeId" in j && j["storeId"].type == JSONType.string)
					onlyStore = j["storeId"].str;
			}
			JSONValue arr = JSONValue.emptyArray;
			synchronized (state.mutex)
			{
				foreach (ref r; syncStores(state.db, onlyStore))
					arr.array ~= syncSummaryToJson(r);
			}
			state.broadcastEvent("store.synced", onlyStore);
			JSONValue resp;
			resp["results"] = arr;
			sendJson(sock, 200, "OK", resp);
			return;
		}

		if (method == "GET" && path == "/v1/sync/export")
		{
			JSONValue resp;
			synchronized (state.mutex)
			{
				auto storeParam = ("store" in query) ? [query["store"]] : subscribedStoreIds(loadStores());
				auto entries = queryEntries(state.db, storeParam, "", "topic", "", false, 5000);
				JSONValue ea = JSONValue.emptyArray;
				foreach (ref e; entries) ea.array ~= exportEntryBlob(e);
				resp["entries"] = ea;

				JSONValue va = JSONValue.emptyArray;
				auto vs = state.db.prepare("SELECT entry_hash FROM entry_views;");
				while (vs.stepRow()) va.array ~= JSONValue(vs.colText(0));
				vs.finalize();
				resp["views"] = va;
			}
			sendJson(sock, 200, "OK", resp);
			return;
		}

		if (method == "POST" && path == "/v1/sync/import")
		{
			auto j = parseJSON(bodyStr);
			auto storeId = ("storeId" in j && j["storeId"].type == JSONType.string) ? j["storeId"].str : "personal";
			long imported = 0;
			synchronized (state.mutex)
			{
				if ("entries" in j && j["entries"].type == JSONType.array)
				{
					foreach (item; j["entries"].array)
					{
						string h;
						if (importEntryBlob(state.db, item, storeId, h))
							imported++;
					}
				}
				if ("views" in j && j["views"].type == JSONType.array)
				{
					foreach (vh; j["views"].array)
						if (vh.type == JSONType.string)
							markEntryViewed(state.db, vh.str, true, "http-import");
				}
			}
			state.broadcastEvent("store.synced", storeId);
			JSONValue resp;
			resp["ok"] = true;
			resp["imported"] = imported;
			sendJson(sock, 200, "OK", resp);
			return;
		}

		if (method == "GET" && path == "/v1/topics")
		{
			JSONValue resp;
			synchronized (state.mutex)
			{
				auto ids = resolveStoreFilter(query);
				auto topics = listTopics(state.db, ids);
				JSONValue arr = JSONValue.emptyArray;
				foreach (ref t; topics)
				{
					JSONValue jt;
					jt["path"] = t.path;
					jt["parentPath"] = t.parentPath;
					jt["scope"] = t.scope_;
					jt["project"] = t.project;
					jt["slug"] = t.slug;
					jt["status"] = t.status;
					jt["pinned"] = t.pinned;
					jt["description"] = t.description;
					jt["entryCount"] = t.entryCount;
					jt["unviewedCount"] = t.unviewedCount;
					JSONValue al = JSONValue.emptyArray;
					foreach (a; t.aliases) al.array ~= JSONValue(a);
					jt["aliases"] = al;
					arr.array ~= jt;
				}
				resp["topics"] = arr;
			}
			sendJson(sock, 200, "OK", resp);
			return;
		}

		if (method == "POST" && path == "/v1/topics/concrete")
		{
			auto j = parseJSON(bodyStr);
			auto tp = ("path" in j && j["path"].type == JSONType.string) ? j["path"].str : "";
			bool pin = !("pinned" in j && j["pinned"].type == JSONType.false_);
			auto alias_ = ("alias" in j && j["alias"].type == JSONType.string) ? j["alias"].str : "";
			auto desc = ("description" in j && j["description"].type == JSONType.string) ? j["description"].str : "";
			if (!tp.length) { sendError(sock, 400, "Missing topic path"); return; }
			synchronized (state.mutex)
				concreteTopic(state.db, tp, pin, alias_, desc);
			state.broadcastEvent("topic.updated", tp);
			JSONValue resp;
			resp["ok"] = true;
			resp["path"] = normalizeTopicPath(tp);
			sendJson(sock, 200, "OK", resp);
			return;
		}

		if (method == "POST" && path == "/v1/topics/merge")
		{
			auto j = parseJSON(bodyStr);
			auto fromP = ("from" in j && j["from"].type == JSONType.string) ? j["from"].str : "";
			auto intoP = ("into" in j && j["into"].type == JSONType.string) ? j["into"].str : "";
			if (!fromP.length || !intoP.length) { sendError(sock, 400, "Missing from or into path"); return; }
			synchronized (state.mutex)
				mergeTopics(state.db, fromP, intoP);
			state.broadcastEvent("topic.updated", intoP);
			JSONValue resp;
			resp["ok"] = true;
			sendJson(sock, 200, "OK", resp);
			return;
		}

		if (method == "POST" && path == "/v1/topics/view")
		{
			auto j = parseJSON(bodyStr);
			auto tp = ("path" in j && j["path"].type == JSONType.string) ? j["path"].str : "";
			synchronized (state.mutex)
				markTopicViewed(state.db, tp);
			state.broadcastEvent("entry.viewed", tp);
			JSONValue resp;
			resp["ok"] = true;
			sendJson(sock, 200, "OK", resp);
			return;
		}

		if (method == "GET" && path == "/v1/tree")
		{
			auto lens = ("lens" in query && isValidLens(query["lens"])) ? query["lens"] : "topic";
			JSONValue resp;
			synchronized (state.mutex)
			{
				auto ids = resolveStoreFilter(query);
				auto tree = buildHierarchyTree(state.db, lens, ids);
				JSONValue arr = JSONValue.emptyArray;
				foreach (ref n; tree) arr.array ~= treeNodeToJson(n);
				resp["lens"] = lens;
				resp["nodes"] = arr;
			}
			sendJson(sock, 200, "OK", resp);
			return;
		}

		if (method == "GET" && path == "/v1/entries")
		{
			auto lens = ("lens" in query && isValidLens(query["lens"])) ? query["lens"] : "topic";
			auto topic = ("topic" in query) ? query["topic"] : "";
			auto qstr = ("q" in query) ? query["q"] : "";
			bool unv = ("unviewed" in query && (query["unviewed"] == "1" || query["unviewed"] == "true"));
			int lim = 80;
			if (auto lp = "limit" in query) { try lim = (*lp).to!int; catch (Exception) {} }
			JSONValue resp;
			synchronized (state.mutex)
			{
				auto ids = resolveStoreFilter(query);
				auto entries = queryEntries(state.db, ids, topic, lens, qstr, unv, lim);
				JSONValue arr = JSONValue.emptyArray;
				foreach (ref e; entries) arr.array ~= entryToJson(e);
				resp["entries"] = arr;
			}
			sendJson(sock, 200, "OK", resp);
			return;
		}

		if (method == "POST" && path == "/v1/entries")
		{
			auto j = parseJSON(bodyStr);
			string gs(string k, string def = "") { return (k in j && j[k].type == JSONType.string) ? j[k].str : def; }
			long gl(string k) { return (k in j && j[k].type == JSONType.integer) ? j[k].integer : 0; }
			FileEntryInput inp;
			inp.title = gs("title");
			inp.summary = gs("summary");
			inp.bodyMd = gs("bodyMarkdown", gs("body", ""));
			inp.primaryTopic = gs("primaryTopic", gs("topic", "personal/_workspace/general"));
			inp.storeId = gs("storeId", gs("store", "personal"));
			inp.harness = gs("harness", "manual");
			inp.model = gs("model");
			inp.machine = gs("machine");
			inp.sourceSession = gs("sourceSession");
			inp.sourceUrl = gs("sourceUrl");
			inp.filesChanged = gl("filesChanged");
			inp.additions = gl("additions");
			inp.deletions = gl("deletions");
			if ("alsoIn" in j && j["alsoIn"].type == JSONType.array)
				foreach (it; j["alsoIn"].array)
					if (it.type == JSONType.string)
						inp.alsoIn ~= it.str;
			if ("nestedSurface" in j && (j["nestedSurface"].type == JSONType.object || j["nestedSurface"].type == JSONType.array))
				inp.a2uiJson = j["nestedSurface"].toString();
			else if ("a2uiJson" in j && j["a2uiJson"].type == JSONType.string)
				inp.a2uiJson = j["a2uiJson"].str;
			if (!inp.title.strip().length)
			{
				sendError(sock, 400, "Entry title is required");
				return;
			}
			FileEntryResult res;
			synchronized (state.mutex)
				res = fileEntry(state.db, inp);
			state.broadcastEvent("entry.filed", res.entryHash);
			JSONValue resp;
			resp["entryHash"] = res.entryHash;
			resp["primaryTopic"] = res.primaryTopic;
			resp["existed"] = res.existed;
			sendJson(sock, 200, "OK", resp);
			return;
		}

		if (method == "POST" && path == "/v1/entries/view")
		{
			auto j = parseJSON(bodyStr);
			auto hash = ("entryHash" in j && j["entryHash"].type == JSONType.string) ? j["entryHash"].str : "";
			bool viewed = !("viewed" in j && j["viewed"].type == JSONType.false_);
			if (!hash.length) { sendError(sock, 400, "entryHash required"); return; }
			synchronized (state.mutex)
				markEntryViewed(state.db, hash, viewed);
			state.broadcastEvent("entry.viewed", hash);
			JSONValue resp;
			resp["ok"] = true;
			resp["entryHash"] = hash;
			resp["viewed"] = viewed;
			sendJson(sock, 200, "OK", resp);
			return;
		}

		if (method == "GET" && path == "/v1/analytics/unviewed")
		{
			int days = 14;
			if (auto dp = "days" in query) { try days = (*dp).to!int; catch (Exception) {} }
			JSONValue stats;
			synchronized (state.mutex)
				stats = computeAnalytics(state.db, resolveStoreFilter(query), days);
			sendJson(sock, 200, "OK", stats);
			return;
		}

		if (method == "GET" && path == "/v1/surfaces/home")
		{
			int days = 14;
			if (auto dp = "days" in query) { try days = (*dp).to!int; catch (Exception) {} }
			JSONValue surf;
			synchronized (state.mutex)
				surf = buildHomeSurface(state.db, resolveStoreFilter(query), days);
			sendJson(sock, 200, "OK", surf);
			return;
		}

		if (method == "GET" && path == "/v1/surfaces/topic")
		{
			auto lens = ("lens" in query && isValidLens(query["lens"])) ? query["lens"] : "topic";
			auto topic = ("path" in query) ? query["path"] : (("topic" in query) ? query["topic"] : "");
			auto qstr = ("q" in query) ? query["q"] : "";
			bool unv = ("unviewed" in query && (query["unviewed"] == "1" || query["unviewed"] == "true"));
			JSONValue surf;
			synchronized (state.mutex)
				surf = buildTopicSurface(state.db, topic, lens, resolveStoreFilter(query), qstr, unv);
			sendJson(sock, 200, "OK", surf);
			return;
		}

		if (method == "GET" && path.startsWith("/v1/surfaces/entry/"))
		{
			auto hash = decodeSafe(path["/v1/surfaces/entry/".length .. $]);
			JSONValue surf;
			synchronized (state.mutex)
				surf = buildEntrySurface(state.db, hash);
			if ("error" in surf)
				sendError(sock, 404, "Entry not found");
			else
				sendJson(sock, 200, "OK", surf);
			return;
		}

		if (method == "POST" && path == "/v1/ingest/chat-atlas")
		{
			int days = 14;
			string storeId = "personal";
			if (bodyStr.strip().length)
			{
				auto j = parseJSON(bodyStr);
				if ("sinceDays" in j && j["sinceDays"].type == JSONType.integer)
					days = cast(int) j["sinceDays"].integer;
				if ("storeId" in j && j["storeId"].type == JSONType.string)
					storeId = j["storeId"].str;
			}
			IngestSummary sum;
			synchronized (state.mutex)
				sum = ingestFromChatAtlas(state.db, days, storeId);
			state.broadcastEvent("store.synced", "chat-atlas");
			JSONValue resp;
			resp["ok"] = sum.ok;
			resp["imported"] = sum.imported;
			resp["skipped"] = sum.skipped;
			resp["source"] = sum.source;
			resp["message"] = sum.message;
			sendJson(sock, 200, "OK", resp);
			return;
		}

		if (method == "POST" && path == "/v1/engine/shutdown")
		{
			if (!state.config.allowShutdown)
			{
				sendError(sock, 403, "Shutdown disabled in serve mode");
				return;
			}
			JSONValue resp;
			resp["ok"] = true;
			resp["stopping"] = true;
			sendJson(sock, 200, "OK", resp);
			state.stopFlag = true;
			return;
		}

		sendError(sock, 404, "Unknown route: " ~ method ~ " " ~ path);
	}
	catch (Exception e)
	{
		sendError(sock, 400, e.msg);
	}
}

void runHttpServer(EngineState state) @trusted
{
	auto listener = new TcpSocket();
	listener.setOption(SocketOptionLevel.SOCKET, SocketOption.REUSEADDR, true);
	auto addr = new InternetAddress(state.config.host, state.config.port);
	listener.bind(addr);
	listener.listen(64);

	scope (exit) safeClose(listener);

	auto readSet = new SocketSet(1);
	while (!state.stopFlag)
	{
		readSet.reset();
		readSet.add(listener);
		int ready = Socket.select(readSet, null, null, dur!"msecs"(200));
		if (ready <= 0 || !readSet.isSet(listener))
			continue;

		Socket client = null;
		try
		{
			client = listener.accept();
		}
		catch (SocketAcceptException)
		{
			continue;
		}
		if (client !is null && client.isAlive)
		{
			auto worker = new Thread(() { handleRequest(state, client); });
			worker.isDaemon = true;
			worker.start();
		}
	}
}
