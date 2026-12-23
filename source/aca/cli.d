/// FreeCLI command router supporting `--json` on every subcommand.
module aca.cli;

import std.algorithm : canFind, startsWith;
import std.array : split;
import std.conv : to;
import std.exception : enforce;
import std.file : exists, readText;
import std.json;
import std.path : buildPath, dirName;
import std.process : Config, environment, spawnProcess;
import std.stdio : stderr, stdin, stdout, writeln;
import std.string : indexOf, strip;

import aca.a2ui_gen;
import aca.httpd;
import aca.ingest;
import aca.ipc;
import aca.schema;
import aca.sqlite_dyn;
import aca.stores;
import aca.version_info;

class UsageException : Exception
{
	this(string msg) @safe pure { super(msg); }
}

private bool hasFlag(const(string)[] args, string flag) @nogc nothrow pure
{
	foreach (a; args)
		if (a == flag)
			return true;
	return false;
}

private string getOpt(const(string)[] args, string name, string def = "") @trusted
{
	foreach (i, a; args)
	{
		if (a == name && i + 1 < args.length)
			return args[i + 1];
		if (a.startsWith(name ~ "="))
			return a[name.length + 1 .. $];
	}
	return def;
}

private string[] getMultiOpt(const(string)[] args, string name) @trusted
{
	string[] vals;
	for (size_t i = 0; i < args.length; i++)
	{
		if (args[i] == name && i + 1 < args.length)
		{
			vals ~= args[i + 1];
			i++;
		}
		else if (args[i].startsWith(name ~ "="))
		{
			vals ~= args[i][name.length + 1 .. $];
		}
	}
	return vals;
}

private ushort resolvePort(const(string)[] args) @trusted
{
	auto p = getOpt(args, "--port", "");
	if (!p.length) p = getOpt(args, "-port", "");
	if (!p.length) p = environment.get("ACA_HTTP_PORT", "");
	if (p.length)
	{
		try return p.to!ushort;
		catch (Exception) {}
	}
	return DEFAULT_HTTP_PORT;
}

private SqliteDb openDb() @trusted
{
	auto db = new SqliteDb(defaultDbPath());
	initSchema(db);
	return db;
}

private void writeJsonOut(JSONValue j) @trusted
{
	writeln(j.toPrettyString());
}

private CommitInfo parseCommitArg(string raw) @trusted
{
	// Format: SHA:REPO:MESSAGE (message optional)
	CommitInfo c;
	auto parts = raw.split(':');
	if (parts.length >= 1) c.sha = parts[0].strip();
	if (parts.length >= 2) c.repo = parts[1].strip();
	if (parts.length >= 3)
	{
		string msg;
		foreach (i; 2 .. parts.length)
			msg = i == 2 ? parts[i] : msg ~ ":" ~ parts[i];
		c.message = msg.strip();
	}
	return c;
}

int runCli(string[] args) @trusted
{
	if (args.length <= 1)
		return cmdStatus(args[1 .. $]);

	auto cmd = args[1];
	auto rest = args[2 .. $];

	if (cmd == "--version" || cmd == "-V" || cmd == "version")
	{
		if (hasFlag(rest, "--json") || hasFlag(rest, "-json"))
		{
			JSONValue v;
			v["name"] = "agent-chat-aggregator";
			v["version"] = APP_VERSION;
			writeJsonOut(v);
		}
		else
		{
			writeln(APP_VERSION);
		}
		return 0;
	}

	switch (cmd)
	{
		case "status": return cmdStatus(rest);
		case "stores": return cmdStores(rest);
		case "topics": return cmdTopics(rest);
		case "file": return cmdFile(rest);
		case "ingest": return cmdIngest(rest);
		case "sync": return cmdSync(rest);
		case "analytics": return cmdAnalytics(rest);
		case "engine": return cmdEngine(rest);
		case "serve": return cmdServe(rest);
		case "gui": return cmdGui();
		default:
			throw new UsageException("Unknown command: " ~ cmd ~ " (run `agent-chat-aggregator ?` for help)");
	}
}

private int cmdStatus(const(string)[] args) @trusted
{
	auto db = openDb();
	scope (exit) db.close();
	auto stores = loadStores();
	auto ids = subscribedStoreIds(stores);
	auto stats = computeAnalytics(db, ids, 14);

	if (hasFlag(args, "--json") || hasFlag(args, "-json"))
	{
		JSONValue out_;
		out_["ok"] = true;
		out_["version"] = APP_VERSION;
		out_["dbPath"] = defaultDbPath();
		out_["storesConfigPath"] = storesConfigPath();
		out_["machine"] = localMachineName();
		out_["subscribedStores"] = cast(long) ids.length;
		out_["analytics"] = stats;
		writeJsonOut(out_);
		return 0;
	}

	writeln("Agent Chat Aggregator ", APP_VERSION);
	writeln("  DB:        ", defaultDbPath());
	writeln("  Stores:    ", stores.length, " configured (", ids.length, " subscribed)");
	writeln("  Entries:   ", stats["totalEntries"].integer, " (", stats["unviewedEntries"].integer, " unviewed, ", stats["dedupSaved"].integer, " duplicates merged)");
	writeln("  Commits:   ", stats["totalCommits"].integer, " (", stats["unviewedCommits"].integer, " unviewed)");
	writeln("  Topics:    ", stats["activeTopics"].integer, " (", stats["concretedTopics"].integer, " concreted)");
	return 0;
}

private int cmdStores(const(string)[] args) @trusted
{
	auto sub = args.length ? args[0] : "list";
	auto rest = args.length > 1 ? args[1 .. $] : [];
	bool wantJson = hasFlag(args, "--json") || hasFlag(args, "-json");

	if (sub == "list" || sub == "--json" || sub == "-json")
	{
		auto stores = loadStores();
		if (wantJson)
		{
			JSONValue arr = JSONValue.emptyArray;
			foreach (ref s; stores) arr.array ~= storeToJson(s);
			JSONValue out_;
			out_["stores"] = arr;
			out_["configPath"] = storesConfigPath();
			writeJsonOut(out_);
		}
		else
		{
			foreach (ref s; stores)
				writeln(s.subscribed ? "[*] " : "[ ] ", s.id, " (", s.level, "/", s.backend, ") ", s.label);
		}
		return 0;
	}

	if (sub == "add")
	{
		StoreConfig s;
		s.id = normalizeSlug(getOpt(rest, "--id"));
		if (!s.id.length || s.id == "general")
			throw new UsageException("stores add requires --id");
		s.label = getOpt(rest, "--label", s.id);
		s.level = getOpt(rest, "--level", "org");
		s.backend = getOpt(rest, "--backend", "folder");
		s.subscribed = !hasFlag(rest, "--unsubscribed");
		s.path = getOpt(rest, "--path");
		s.url = getOpt(rest, "--url");
		s.folderId = getOpt(rest, "--folder-id");
		s.tokenEnv = getOpt(rest, "--token-env");
		s.tokenFile = getOpt(rest, "--token-file");
		if (!isValidStoreLevel(s.level))
			throw new UsageException("Invalid --level (use personal|org|team|domain)");
		if (!isValidStoreBackend(s.backend))
			throw new UsageException("Invalid --backend (use local|folder|gdrive|http)");

		auto stores = loadStores();
		bool found;
		foreach (ref ex; stores)
		{
			if (ex.id == s.id)
			{
				ex = s;
				found = true;
				break;
			}
		}
		if (!found) stores ~= s;
		saveStores(stores);

		if (wantJson) writeJsonOut(storeToJson(s));
		else writeln("Saved store ", s.id, " (", s.level, "/", s.backend, ")");
		return 0;
	}

	if (sub == "subscribe" || sub == "unsubscribe")
	{
		if (!rest.length) throw new UsageException("stores " ~ sub ~ " requires <id>");
		auto id = normalizeSlug(rest[0]);
		auto stores = loadStores();
		bool matched;
		foreach (ref s; stores)
		{
			if (s.id == id)
			{
				s.subscribed = (sub == "subscribe");
				matched = true;
			}
		}
		if (!matched) throw new UsageException("Unknown store: " ~ id);
		saveStores(stores);
		if (wantJson) writeJsonOut(JSONValue(["ok": JSONValue(true), "id": JSONValue(id), "subscribed": JSONValue(sub == "subscribe")]));
		else writeln(sub, "d: ", id);
		return 0;
	}

	if (sub == "remove")
	{
		if (!rest.length) throw new UsageException("stores remove requires <id>");
		auto id = normalizeSlug(rest[0]);
		StoreConfig[] kept;
		foreach (s; loadStores())
			if (s.id != id)
				kept ~= s;
		if (!kept.length) kept = defaultStores();
		saveStores(kept);
		if (wantJson) writeJsonOut(JSONValue(["ok": JSONValue(true), "removed": JSONValue(id)]));
		else writeln("Removed store: ", id);
		return 0;
	}

	throw new UsageException("Unknown stores subcommand: " ~ sub);
}

private int cmdTopics(const(string)[] args) @trusted
{
	auto db = openDb();
	scope (exit) db.close();
	bool wantJson = hasFlag(args, "--json") || hasFlag(args, "-json");

	if (args.length && args[0] == "concrete")
	{
		if (args.length < 2) throw new UsageException("topics concrete requires <path>");
		auto p = args[1];
		bool pin = hasFlag(args[2 .. $], "--pin");
		auto alias_ = getOpt(args[2 .. $], "--alias");
		auto desc = getOpt(args[2 .. $], "--description");
		concreteTopic(db, p, pin, alias_, desc);
		auto norm = normalizeTopicPath(p);
		if (wantJson) writeJsonOut(JSONValue(["ok": JSONValue(true), "path": JSONValue(norm), "pinned": JSONValue(pin)]));
		else writeln("Concreted topic: ", norm);
		return 0;
	}

	if (args.length && args[0] == "merge")
	{
		if (args.length < 3) throw new UsageException("topics merge requires <from-path> <into-path>");
		mergeTopics(db, args[1], args[2]);
		if (wantJson) writeJsonOut(JSONValue(["ok": JSONValue(true), "from": JSONValue(args[1]), "into": JSONValue(args[2])]));
		else writeln("Merged ", args[1], " into ", args[2]);
		return 0;
	}

	auto lens = getOpt(args, "--lens", "topic");
	auto ids = subscribedStoreIds(loadStores());
	if (wantJson)
	{
		JSONValue out_;
		out_["lens"] = lens;
		JSONValue arr = JSONValue.emptyArray;
		foreach (ref t; listTopics(db, ids))
		{
			JSONValue jt;
			jt["path"] = t.path;
			jt["status"] = t.status;
			jt["pinned"] = t.pinned;
			jt["entryCount"] = t.entryCount;
			jt["unviewedCount"] = t.unviewedCount;
			JSONValue al = JSONValue.emptyArray;
			foreach (a; t.aliases) al.array ~= JSONValue(a);
			jt["aliases"] = al;
			arr.array ~= jt;
		}
		out_["topics"] = arr;
		JSONValue tree = JSONValue.emptyArray;
		foreach (ref n; buildHierarchyTree(db, lens, ids))
			tree.array ~= treeNodeToJson(n);
		out_["tree"] = tree;
		writeJsonOut(out_);
	}
	else
	{
		foreach (ref t; listTopics(db, ids))
			writeln(t.status == "concreted" ? "[*] " : "[ ] ", t.path, " (", t.entryCount, " entries, ", t.unviewedCount, " new)");
	}
	return 0;
}

private int cmdFile(const(string)[] args) @trusted
{
	auto db = openDb();
	scope (exit) db.close();
	bool wantJson = hasFlag(args, "--json") || hasFlag(args, "-json");

	FileEntryInput inp;
	if (hasFlag(args, "--stdin"))
	{
		string raw;
		char[4096] buf;
		while (!stdin.eof)
		{
			auto line = stdin.readln();
			if (!line.length) break;
			raw ~= line;
		}
		auto j = parseJSON(raw);
		string gs(string k, string def = "") { return (k in j && j[k].type == JSONType.string) ? j[k].str : def; }
		inp.title = gs("title");
		inp.summary = gs("summary");
		inp.bodyMd = gs("bodyMarkdown", gs("body", ""));
		inp.primaryTopic = gs("primaryTopic", gs("topic", ""));
		inp.storeId = gs("storeId", gs("store", "personal"));
		inp.harness = gs("harness", "antigravity");
		inp.model = gs("model");
		inp.machine = gs("machine");
		inp.sourceSession = gs("sourceSession");
		inp.createdAt = gs("createdAt");
		if ("alsoIn" in j && j["alsoIn"].type == JSONType.array)
			foreach (it; j["alsoIn"].array)
				if (it.type == JSONType.string)
					inp.alsoIn ~= it.str;
		if ("nestedSurface" in j)
			inp.a2uiJson = j["nestedSurface"].toString();
	}
	else
	{
		inp.primaryTopic = getOpt(args, "--topic");
		inp.title = getOpt(args, "--title");
		inp.summary = getOpt(args, "--summary");
		inp.bodyMd = getOpt(args, "--body");
		auto bodyFile = getOpt(args, "--body-file");
		if (bodyFile.length && exists(bodyFile))
			inp.bodyMd = readText(bodyFile);
		inp.alsoIn = getMultiOpt(args, "--also-in");
		inp.storeId = getOpt(args, "--store", "personal");
		inp.harness = getOpt(args, "--harness", "antigravity");
		inp.model = getOpt(args, "--model");
		inp.machine = getOpt(args, "--machine");
		inp.sourceSession = getOpt(args, "--session-id");
		inp.sourceUrl = getOpt(args, "--url");
		inp.createdAt = getOpt(args, "--created-at");
		auto a2uiFile = getOpt(args, "--a2ui-file");
		if (a2uiFile.length && exists(a2uiFile))
			inp.a2uiJson = readText(a2uiFile);
		foreach (rawC; getMultiOpt(args, "--commit"))
			inp.commits ~= parseCommitArg(rawC);
		auto fStr = getOpt(args, "--files");
		auto aStr = getOpt(args, "--add");
		auto dStr = getOpt(args, "--del");
		if (fStr.length) inp.filesChanged = fStr.to!long;
		if (aStr.length) inp.additions = aStr.to!long;
		if (dStr.length) inp.deletions = dStr.to!long;
	}

	if (!inp.primaryTopic.length || !inp.title.length)
		throw new UsageException("file requires --topic and --title (or --stdin JSON)");

	auto res = fileEntry(db, inp);
	if (wantJson)
	{
		JSONValue out_;
		out_["ok"] = true;
		out_["entryHash"] = res.entryHash;
		out_["primaryTopic"] = res.primaryTopic;
		out_["existed"] = res.existed;
		writeJsonOut(out_);
	}
	else
	{
		writeln(res.existed ? "Deduplicated existing entry: " : "Filed entry: ", res.entryHash, " -> ", res.primaryTopic);
	}
	return 0;
}

private int cmdIngest(const(string)[] args) @trusted
{
	auto db = openDb();
	scope (exit) db.close();
	auto sinceRaw = getOpt(args, "--since", "14d");
	if (sinceRaw.length && sinceRaw[$ - 1] == 'd')
		sinceRaw = sinceRaw[0 .. $ - 1];
	int days = 14;
	try days = sinceRaw.to!int;
	catch (Exception) days = 14;
	auto storeId = getOpt(args, "--store", "personal");
	auto sum = ingestFromChatAtlas(db, days, storeId);

	if (hasFlag(args, "--json") || hasFlag(args, "-json"))
	{
		JSONValue out_;
		out_["ok"] = sum.ok;
		out_["imported"] = sum.imported;
		out_["skipped"] = sum.skipped;
		out_["source"] = sum.source;
		out_["message"] = sum.message;
		writeJsonOut(out_);
	}
	else
	{
		writeln(sum.message, " (imported=", sum.imported, ", skipped=", sum.skipped, ")");
	}
	return sum.ok ? 0 : 1;
}

private int cmdSync(const(string)[] args) @trusted
{
	auto db = openDb();
	scope (exit) db.close();
	auto only = getOpt(args, "--store");
	auto res = syncStores(db, only);
	if (hasFlag(args, "--json") || hasFlag(args, "-json"))
	{
		JSONValue arr = JSONValue.emptyArray;
		foreach (ref r; res) arr.array ~= syncSummaryToJson(r);
		JSONValue out_;
		out_["results"] = arr;
		writeJsonOut(out_);
	}
	else
	{
		foreach (ref r; res)
			writeln(r.ok ? "[ok] " : "[err] ", r.storeId, " (", r.backend, "): ", r.message, " (pushed=", r.pushedBlobs, ", pulled=", r.pulledBlobs, ", views=", r.pulledViews, ")");
	}
	return 0;
}

private int cmdAnalytics(const(string)[] args) @trusted
{
	auto db = openDb();
	scope (exit) db.close();
	int days = 14;
	auto ds = getOpt(args, "--days", "14");
	try days = ds.to!int;
	catch (Exception) {}
	auto stats = computeAnalytics(db, subscribedStoreIds(loadStores()), days);
	if (hasFlag(args, "--json") || hasFlag(args, "-json"))
		writeJsonOut(stats);
	else
	{
		writeln("Unviewed updates: ", stats["unviewedEntries"].integer, " / ", stats["totalEntries"].integer);
		writeln("Unviewed commits: ", stats["unviewedCommits"].integer, " / ", stats["totalCommits"].integer);
		writeln("Duplicates merged: ", stats["dedupSaved"].integer);
		writeln("Topics concreted: ", stats["concretedTopics"].integer, " / ", stats["activeTopics"].integer);
	}
	return 0;
}

private int cmdEngine(const(string)[] args) @trusted
{
	auto sub = args.length ? args[0] : "status";
	auto rest = args.length > 1 ? args[1 .. $] : [];
	auto port = resolvePort(rest);
	bool wantJson = hasFlag(args, "--json") || hasFlag(args, "-json");

	if (sub == "run")
	{
		ServerConfig cfg;
		cfg.host = "127.0.0.1";
		cfg.port = port;
		auto listen = getOpt(rest, "-listen");
		if (!listen.length) listen = getOpt(rest, "--listen");
		if (listen.length)
		{
			auto colon = listen.indexOf(':');
			if (colon > 0)
			{
				cfg.host = listen[0 .. colon];
				cfg.port = listen[colon + 1 .. $].to!ushort;
			}
		}
		auto state = new EngineState(cfg);
		scope (exit) state.close();
		startPipeListener(state);
		stderr.writeln("agent-chat-aggregator engine listening on http://", cfg.host, ":", cfg.port, " and ", PIPE_NAME);
		runHttpServer(state);
		return 0;
	}

	if (sub == "status")
	{
		JSONValue info;
		bool running = engineHealthCheck(port, info);
		if (wantJson)
		{
			JSONValue out_;
			out_["running"] = running;
			out_["port"] = port;
			out_["pipe"] = PIPE_NAME;
			if (running) out_["health"] = info;
			writeJsonOut(out_);
		}
		else
		{
			writeln(running ? "Engine running on 127.0.0.1:" ~ port.to!string : "Engine stopped");
		}
		return running ? 0 : 1;
	}

	if (sub == "stop")
	{
		bool stopped = engineRequestShutdown(port);
		if (wantJson) writeJsonOut(JSONValue(["ok": JSONValue(stopped), "port": JSONValue(port)]));
		else writeln(stopped ? "Shutdown requested." : "Engine was not running.");
		return 0;
	}

	throw new UsageException("Unknown engine subcommand: " ~ sub);
}

private int cmdServe(const(string)[] args) @trusted
{
	ServerConfig cfg;
	cfg.host = getOpt(args, "--host", "0.0.0.0");
	cfg.port = resolvePort(args);
	cfg.staticDir = getOpt(args, "--static-dir", "");
	cfg.authTokenEnv = getOpt(args, "--auth-token-env", "");
	cfg.allowShutdown = hasFlag(args, "--allow-shutdown");

	auto state = new EngineState(cfg);
	scope (exit) state.close();
	stderr.writeln("agent-chat-aggregator serve listening on http://", cfg.host, ":", cfg.port);
	if (cfg.staticDir.length)
		stderr.writeln("Serving static SPA from ", cfg.staticDir);
	runHttpServer(state);
	return 0;
}

private int cmdGui() @trusted
{
	import std.file : thisExePath;
	auto exeDir = dirName(thisExePath());
	string[] cands = [
		buildPath(exeDir, "..", "AgentChatAggregator.exe"),
		buildPath(exeDir, "AgentChatAggregator.exe"),
	];
	foreach (c; cands)
	{
		if (exists(c))
		{
			spawnProcess([c], null, Config.detached | Config.suppressConsole);
			return 0;
		}
	}
	stderr.writeln("Desktop executable not found next to agent-chat-aggregator CLI.");
	return 1;
}
