/// Multi-level store subscriptions (`stores.kdl`) and deduplicated sync backends
/// (`local`, `folder`, `gdrive`, `http`). Never persists secret values.
module aca.stores;

import std.algorithm : canFind, endsWith;
import std.array : appender, join, split;
import std.conv : to;
import std.exception : enforce;
import std.file : DirEntry, dirEntries, exists, mkdirRecurse, readText, SpanMode, write, append;
import std.json;
import std.path : buildPath, dirName;
import std.process : Config, environment, execute;
import std.string : indexOf, splitLines, strip, toLower;

import kdl;

import aca.schema;
import aca.sqlite_dyn;

struct StoreConfig
{
	string id;
	string label;
	string level;   // "personal" | "org" | "team" | "domain"
	string backend; // "local" | "folder" | "gdrive" | "http"
	bool subscribed = true;
	string path;      // folder backend directory
	string url;       // http backend base URL
	string folderId;  // gdrive backend folder id ("appDataFolder" or Drive folder id)
	string tokenEnv;  // env var NAME holding token (never the value!)
	string tokenFile; // external file path holding token (never the value!)
}

struct SyncSummary
{
	string storeId;
	string backend;
	bool ok;
	string message;
	long pushedBlobs;
	long pulledBlobs;
	long pulledViews;
}

string storesConfigPath() @trusted
{
	return buildPath(ensureDataDir(), "stores.kdl");
}

private string kdlEscape(string s) @trusted
{
	auto ap = appender!string();
	foreach (char c; s)
	{
		if (c == '\\') ap.put(`\\`);
		else if (c == '"') ap.put(`\"`);
		else if (c == '\n') ap.put(`\n`);
		else if (c == '\r') {}
		else ap.put(c);
	}
	return ap.data;
}

StoreConfig[] defaultStores() @trusted
{
	StoreConfig s;
	s.id = "personal";
	s.label = "Personal (Local)";
	s.level = "personal";
	s.backend = "local";
	s.subscribed = true;
	return [s];
}

private string kdlStrProp(KdlNode node, string name, string def = "") @trusted
{
	auto p = node.property(name);
	if (p !is null)
	{
		if (p.value.kind == KdlValueKind.string_)
			return p.value.asString;
		if (p.value.kind == KdlValueKind.bool_)
			return p.value.asBool ? "true" : "false";
	}
	return def;
}

private bool kdlBoolProp(KdlNode node, string name, bool def = true) @trusted
{
	auto p = node.property(name);
	if (p !is null)
	{
		if (p.value.kind == KdlValueKind.bool_)
			return p.value.asBool;
		if (p.value.kind == KdlValueKind.string_)
			return p.value.asString != "false" && p.value.asString != "0";
	}
	return def;
}

StoreConfig[] loadStores() @trusted
{
	auto path = storesConfigPath();
	if (!exists(path))
	{
		auto defs = defaultStores();
		saveStores(defs);
		return defs;
	}
	try
	{
		auto text = readText(path);
		auto doc = parseKdl(text);
		StoreConfig[] out_;
		foreach (node; doc.nodes)
		{
			if (node.name != "store")
				continue;
			StoreConfig s;
			if (node.arguments.length > 0 && node.arguments[0].kind == KdlValueKind.string_)
				s.id = normalizeSlug(node.arguments[0].asString);
			if (!s.id.length)
				continue;
			s.label = kdlStrProp(node, "label", s.id);
			s.level = kdlStrProp(node, "level", "personal");
			s.backend = kdlStrProp(node, "backend", "local");
			s.subscribed = kdlBoolProp(node, "subscribed", true);
			s.path = kdlStrProp(node, "path", "");
			s.url = kdlStrProp(node, "url", "");
			s.folderId = kdlStrProp(node, "folder-id", "");
			s.tokenEnv = kdlStrProp(node, "token-env", "");
			s.tokenFile = kdlStrProp(node, "token-file", "");
			out_ ~= s;
		}
		if (out_.length == 0)
			return defaultStores();
		return out_;
	}
	catch (Exception)
	{
		return defaultStores();
	}
}

void saveStores(const(StoreConfig)[] stores) @trusted
{
	auto ap = appender!string();
	ap.put("// Agent Chat Aggregator store subscriptions.\n");
	ap.put("// Secrets are never stored here; use token-env (env var name) or token-file.\n\n");
	foreach (s; stores)
	{
		ap.put(`store "` ~ kdlEscape(s.id) ~ `"`);
		ap.put(` label="` ~ kdlEscape(s.label) ~ `"`);
		ap.put(` level="` ~ kdlEscape(s.level) ~ `"`);
		ap.put(` backend="` ~ kdlEscape(s.backend) ~ `"`);
		ap.put(` subscribed=` ~ (s.subscribed ? "#true" : "#false"));
		if (s.path.length) ap.put(` path="` ~ kdlEscape(s.path) ~ `"`);
		if (s.url.length) ap.put(` url="` ~ kdlEscape(s.url) ~ `"`);
		if (s.folderId.length) ap.put(` folder-id="` ~ kdlEscape(s.folderId) ~ `"`);
		if (s.tokenEnv.length) ap.put(` token-env="` ~ kdlEscape(s.tokenEnv) ~ `"`);
		if (s.tokenFile.length) ap.put(` token-file="` ~ kdlEscape(s.tokenFile) ~ `"`);
		ap.put("\n");
	}
	auto p = storesConfigPath();
	auto parent = dirName(p);
	if (!exists(parent))
		mkdirRecurse(parent);
	write(p, ap.data);
}

string[] subscribedStoreIds(const(StoreConfig)[] stores) @trusted
{
	string[] ids;
	foreach (s; stores)
		if (s.subscribed)
			ids ~= s.id;
	if (ids.length == 0 && stores.length > 0)
		ids ~= stores[0].id;
	return ids;
}

JSONValue storeToJson(const ref StoreConfig s) @trusted
{
	JSONValue j;
	j["id"] = s.id;
	j["label"] = s.label;
	j["level"] = s.level;
	j["backend"] = s.backend;
	j["subscribed"] = s.subscribed;
	j["path"] = s.path;
	j["url"] = s.url;
	j["folderId"] = s.folderId;
	j["tokenEnv"] = s.tokenEnv;
	j["tokenFile"] = s.tokenFile;
	return j;
}

JSONValue exportEntryBlob(const ref EntryRecord r) @trusted
{
	auto j = entryToJson(r);
	j["schema"] = "devcentr.aca.blob/v1";
	return j;
}

/// Import a single JSON entry blob into SQLite with full deduplication.
bool importEntryBlob(SqliteDb db, const ref JSONValue j, string storeId, out string outHash) @trusted
{
	if (j.type != JSONType.object)
		return false;
	string gs(string k, string def = "")
	{
		if (k in j && j[k].type == JSONType.string)
			return j[k].str;
		return def;
	}
	auto title = gs("title");
	if (!title.length)
		return false;
	auto summary = gs("summary");
	auto bodyMd = gs("bodyMarkdown", gs("body_md", ""));
	auto primaryTopic = resolveTopicAlias(db, gs("primaryTopic", gs("primary_topic", "personal/_workspace/general")));
	auto sourceSession = gs("sourceSession", gs("source_session", ""));
	auto createdAt = gs("createdAt", gs("created_at", isoNow()));
	auto updatedAt = gs("updatedAt", gs("updated_at", createdAt));
	auto machine = gs("machine", localMachineName());
	auto harness = gs("harness", "manual");
	auto model = gs("model", "");
	auto sourceUrl = gs("sourceUrl", gs("source_url", ""));
	auto hash = gs("entryHash", gs("entry_hash", ""));
	if (!hash.length)
		hash = computeEntryHash(title, summary, bodyMd, primaryTopic, sourceSession, createdAt);
	outHash = hash;

	string a2uiJson = "";
	if ("nestedSurface" in j && (j["nestedSurface"].type == JSONType.object || j["nestedSurface"].type == JSONType.array))
		a2uiJson = j["nestedSurface"].toString();
	else if ("a2ui_json" in j && j["a2ui_json"].type == JSONType.string)
		a2uiJson = j["a2ui_json"].str;

	auto ins = db.prepare(
		"INSERT OR IGNORE INTO entries(entry_hash, source_session, machine, harness, model, title, summary, body_md, "
		~ "primary_topic, a2ui_json, source_url, created_at, updated_at) "
		~ "VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13);"
	);
	ins.bind(1, hash);
	ins.bind(2, sourceSession);
	ins.bind(3, machine);
	ins.bind(4, harness);
	ins.bind(5, model);
	ins.bind(6, title);
	ins.bind(7, summary);
	ins.bind(8, bodyMd);
	ins.bind(9, primaryTopic);
	ins.bind(10, a2uiJson);
	ins.bind(11, sourceUrl);
	ins.bind(12, createdAt);
	ins.bind(13, updatedAt);
	ins.stepDone();
	ins.finalize();

	auto mem = db.prepare(
		"INSERT OR IGNORE INTO entry_memberships(entry_hash, store_id, primary_topic_path, ingested_at) "
		~ "VALUES (?1, ?2, ?3, ?4);"
	);
	mem.bind(1, hash);
	mem.bind(2, storeId);
	mem.bind(3, primaryTopic);
	mem.bind(4, isoNow());
	mem.stepDone();
	mem.finalize();

	auto l1 = db.prepare(
		"INSERT OR IGNORE INTO entry_topic_links(entry_hash, topic_path, is_primary) VALUES (?1, ?2, 1);"
	);
	l1.bind(1, hash);
	l1.bind(2, primaryTopic);
	l1.stepDone();
	l1.finalize();
	ensureTopicChain(db, primaryTopic, createdAt);

	if ("alsoIn" in j && j["alsoIn"].type == JSONType.array)
	{
		foreach (it; j["alsoIn"].array)
		{
			if (it.type != JSONType.string) continue;
			auto alt = resolveTopicAlias(db, it.str);
			auto la = db.prepare(
				"INSERT OR IGNORE INTO entry_topic_links(entry_hash, topic_path, is_primary) VALUES (?1, ?2, 0);"
			);
			la.bind(1, hash);
			la.bind(2, alt);
			la.stepDone();
			la.finalize();
			ensureTopicChain(db, alt, createdAt);
		}
	}

	if ("commits" in j && j["commits"].type == JSONType.array)
	{
		foreach (c; j["commits"].array)
		{
			if (c.type != JSONType.object) continue;
			string cs(string k) { return (k in c && c[k].type == JSONType.string) ? c[k].str : ""; }
			long cl(string k) { return (k in c && c[k].type == JSONType.integer) ? c[k].integer : 0; }
			auto sha = cs("sha");
			if (!sha.length) continue;
			auto ic = db.prepare(
				"INSERT OR IGNORE INTO entry_commits(entry_hash, sha, repo, message, files_changed, additions, deletions, url) "
				~ "VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8);"
			);
			ic.bind(1, hash);
			ic.bind(2, sha);
			ic.bind(3, cs("repo"));
			ic.bind(4, cs("message"));
			ic.bindLong(5, cl("filesChanged"));
			ic.bindLong(6, cl("additions"));
			ic.bindLong(7, cl("deletions"));
			ic.bind(8, cs("url"));
			ic.stepDone();
			ic.finalize();
		}
	}

	// Refresh FTS row
	auto df = db.prepare("DELETE FROM entries_fts WHERE entry_hash = ?1;");
	df.bind(1, hash);
	df.stepDone();
	df.finalize();

	auto inf = db.prepare(
		"INSERT INTO entries_fts(entry_hash, title, summary, body_md, primary_topic, harness, machine) "
		~ "VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7);"
	);
	inf.bind(1, hash);
	inf.bind(2, title);
	inf.bind(3, summary);
	inf.bind(4, bodyMd);
	inf.bind(5, primaryTopic);
	inf.bind(6, harness);
	inf.bind(7, machine);
	inf.stepDone();
	inf.finalize();

	return true;
}

/// Write a single entry blob to a folder-backed store immediately on filing.
void pushEntryToFolderStore(const ref StoreConfig store, const ref EntryRecord r) @trusted
{
	if (store.backend != "folder" || !store.path.length)
		return;
	auto blobsDir = buildPath(store.path, "blobs");
	auto memDir = buildPath(store.path, "memberships");
	if (!exists(blobsDir)) mkdirRecurse(blobsDir);
	if (!exists(memDir)) mkdirRecurse(memDir);
	auto blobPath = buildPath(blobsDir, r.entryHash ~ ".json");
	if (!exists(blobPath))
		write(blobPath, exportEntryBlob(r).toPrettyString());
	JSONValue m;
	m["entryHash"] = r.entryHash;
	m["storeId"] = store.id;
	m["primaryTopic"] = r.primaryTopic;
	m["at"] = isoNow();
	append(buildPath(memDir, store.id ~ ".jsonl"), m.toString() ~ "\n");
}

private string readSecretToken(const ref StoreConfig store) @trusted
{
	if (store.tokenEnv.length)
	{
		auto v = environment.get(store.tokenEnv, "");
		if (v.length) return v.strip();
	}
	if (store.tokenFile.length && exists(store.tokenFile))
	{
		try return readText(store.tokenFile).strip();
		catch (Exception) {}
	}
	return "";
}

private SyncSummary syncFolderStore(SqliteDb db, const ref StoreConfig store) @trusted
{
	SyncSummary sum;
	sum.storeId = store.id;
	sum.backend = store.backend;
	if (!store.path.length)
	{
		sum.message = "Folder backend requires a path.";
		return sum;
	}
	auto blobsDir = buildPath(store.path, "blobs");
	auto memDir = buildPath(store.path, "memberships");
	auto viewsDir = buildPath(store.path, "views");
	if (!exists(blobsDir)) mkdirRecurse(blobsDir);
	if (!exists(memDir)) mkdirRecurse(memDir);
	if (!exists(viewsDir)) mkdirRecurse(viewsDir);

	// Push local blobs belonging to this store
	auto localEntries = queryEntries(db, [store.id], "", "topic", "", false, 5000);
	foreach (ref e; localEntries)
	{
		auto bp = buildPath(blobsDir, e.entryHash ~ ".json");
		if (!exists(bp))
		{
			write(bp, exportEntryBlob(e).toPrettyString());
			sum.pushedBlobs++;
		}
	}

	// Pull blobs from folder into local DB (deduplicated by entry_hash)
	foreach (DirEntry de; dirEntries(blobsDir, "*.json", SpanMode.shallow))
	{
		try
		{
			auto j = parseJSON(readText(de.name));
			string hash;
			if (importEntryBlob(db, j, store.id, hash))
				sum.pulledBlobs++;
		}
		catch (Exception)
		{
		}
	}

	// Merge view state across machines
	auto viewer = localMachineName();
	auto vq = db.prepare("SELECT entry_hash, viewed_at FROM entry_views;");
	auto vap = appender!string();
	while (vq.stepRow())
	{
		JSONValue vj;
		vj["entryHash"] = vq.colText(0);
		vj["viewedAt"] = vq.colText(1);
		vj["viewer"] = viewer;
		vap.put(vj.toString() ~ "\n");
	}
	vq.finalize();
	write(buildPath(viewsDir, viewer ~ ".jsonl"), vap.data);

	foreach (DirEntry de; dirEntries(viewsDir, "*.jsonl", SpanMode.shallow))
	{
		try
		{
			foreach (line; readText(de.name).splitLines())
			{
				auto t = line.strip();
				if (!t.length) continue;
				auto vj = parseJSON(t);
				if ("entryHash" in vj && vj["entryHash"].type == JSONType.string)
				{
					markEntryViewed(db, vj["entryHash"].str, true, "sync");
					sum.pulledViews++;
				}
			}
		}
		catch (Exception)
		{
		}
	}

	sum.ok = true;
	sum.message = "Synced folder store cleanly.";
	return sum;
}

private SyncSummary syncHttpStore(SqliteDb db, const ref StoreConfig store) @trusted
{
	SyncSummary sum;
	sum.storeId = store.id;
	sum.backend = store.backend;
	if (!store.url.length)
	{
		sum.message = "HTTP backend requires a URL.";
		return sum;
	}
	string base = store.url;
	while (base.endsWith("/")) base = base[0 .. $ - 1];
	auto token = readSecretToken(store);

	// Push local entries for this store
	auto localEntries = queryEntries(db, [store.id], "", "topic", "", false, 2000);
	JSONValue arr = JSONValue.emptyArray;
	foreach (ref e; localEntries)
		arr.array ~= exportEntryBlob(e);
	JSONValue payload;
	payload["storeId"] = store.id;
	payload["entries"] = arr;

	string[] postCmd = ["curl", "-sS", "-f", "-X", "POST", "-H", "Content-Type: application/json"];
	if (token.length) postCmd ~= ["-H", "Authorization: Bearer " ~ token];
	auto tmpPayload = buildPath(ensureDataDir(), "sync-tmp.json");
	write(tmpPayload, payload.toString());
	postCmd ~= ["--data-binary", "@" ~ tmpPayload, base ~ "/v1/sync/import"];
	auto pres = execute(postCmd, null, Config.suppressConsole);
	if (pres.status == 0)
		sum.pushedBlobs = cast(long) localEntries.length;

	// Pull remote export
	string[] getCmd = ["curl", "-sS", "-f"];
	if (token.length) getCmd ~= ["-H", "Authorization: Bearer " ~ token];
	getCmd ~= [base ~ "/v1/sync/export?store=" ~ store.id];
	auto gres = execute(getCmd, null, Config.suppressConsole);
	if (gres.status != 0)
	{
		sum.ok = false;
		sum.message = "HTTP sync failed: " ~ gres.output.strip();
		return sum;
	}
	try
	{
		auto exp = parseJSON(gres.output);
		if ("entries" in exp && exp["entries"].type == JSONType.array)
		{
			foreach (item; exp["entries"].array)
			{
				string hash;
				if (importEntryBlob(db, item, store.id, hash))
					sum.pulledBlobs++;
			}
		}
		if ("views" in exp && exp["views"].type == JSONType.array)
		{
			foreach (vh; exp["views"].array)
			{
				if (vh.type == JSONType.string)
				{
					markEntryViewed(db, vh.str, true, "http-sync");
					sum.pulledViews++;
				}
			}
		}
		sum.ok = true;
		sum.message = "Synced HTTP cloud store.";
	}
	catch (Exception e)
	{
		sum.message = "Invalid HTTP sync payload: " ~ e.msg;
	}
	return sum;
}

private SyncSummary syncGdriveStore(SqliteDb db, const ref StoreConfig store) @trusted
{
	SyncSummary sum;
	sum.storeId = store.id;
	sum.backend = store.backend;
	auto token = readSecretToken(store);
	if (!token.length)
	{
		sum.message = "Google Drive sync requires an OAuth access token via token-env (default ACA_GDRIVE_TOKEN) or token-file.";
		return sum;
	}
	auto parent = store.folderId.length ? store.folderId : "appDataFolder";
	auto listUrl = "https://www.googleapis.com/drive/v3/files?spaces="
		~ (parent == "appDataFolder" ? "appDataFolder" : "drive")
		~ "&fields=files(id,name,mimeType)&pageSize=100";
	if (parent != "appDataFolder")
		listUrl ~= "&q='" ~ parent ~ "'+in+parents+and+trashed=false";

	auto lres = execute(
		["curl", "-sS", "-f", "-H", "Authorization: Bearer " ~ token, listUrl],
		null,
		Config.suppressConsole,
	);
	if (lres.status != 0)
	{
		sum.message = "Google Drive list failed: " ~ lres.output.strip();
		return sum;
	}
	try
	{
		auto listed = parseJSON(lres.output);
		if ("files" in listed && listed["files"].type == JSONType.array)
		{
			foreach (f; listed["files"].array)
			{
				auto name = ("name" in f && f["name"].type == JSONType.string) ? f["name"].str : "";
				auto fid = ("id" in f && f["id"].type == JSONType.string) ? f["id"].str : "";
				if (!fid.length || !name.endsWith(".aca.json"))
					continue;
				auto dres = execute(
					["curl", "-sS", "-f", "-H", "Authorization: Bearer " ~ token,
						"https://www.googleapis.com/drive/v3/files/" ~ fid ~ "?alt=media"],
					null,
					Config.suppressConsole,
				);
				if (dres.status == 0)
				{
					string hash;
					auto parsedBlob = parseJSON(dres.output);
					if (importEntryBlob(db, parsedBlob, store.id, hash))
						sum.pulledBlobs++;
				}
			}
		}
		sum.ok = true;
		sum.message = "Synced Google Drive store (" ~ parent ~ ").";
	}
	catch (Exception e)
	{
		sum.message = "Google Drive sync parse error: " ~ e.msg;
	}
	return sum;
}

SyncSummary[] syncStores(SqliteDb db, string onlyStoreId = "") @trusted
{
	auto stores = loadStores();
	SyncSummary[] results;
	foreach (ref s; stores)
	{
		if (onlyStoreId.length && s.id != onlyStoreId)
			continue;
		if (!onlyStoreId.length && !s.subscribed)
			continue;
		if (s.backend == "local")
		{
			results ~= SyncSummary(s.id, s.backend, true, "Local store is already up to date.", 0, 0, 0);
		}
		else if (s.backend == "folder")
		{
			results ~= syncFolderStore(db, s);
		}
		else if (s.backend == "http")
		{
			results ~= syncHttpStore(db, s);
		}
		else if (s.backend == "gdrive")
		{
			results ~= syncGdriveStore(db, s);
		}
		else
		{
			results ~= SyncSummary(s.id, s.backend, false, "Unsupported backend: " ~ s.backend, 0, 0, 0);
		}
	}
	return results;
}

JSONValue syncSummaryToJson(const ref SyncSummary s) @trusted
{
	JSONValue j;
	j["storeId"] = s.storeId;
	j["backend"] = s.backend;
	j["ok"] = s.ok;
	j["message"] = s.message;
	j["pushedBlobs"] = s.pushedBlobs;
	j["pulledBlobs"] = s.pulledBlobs;
	j["pulledViews"] = s.pulledViews;
	return j;
}
