/// Entry filing, deterministic deduplication, and read-only Chat Atlas ingestion.
module aca.ingest;

import std.algorithm : canFind;
import std.array : split;
import std.conv : to;
import std.datetime.systime : SysTime;
import std.file : exists;
import std.json;
import std.path : buildPath;
import std.process : Config, environment, execute;
import std.string : indexOf, strip, toLower;

import aca.schema;
import aca.sqlite_dyn;
import aca.stores;

struct FileEntryInput
{
	string title;
	string summary;
	string bodyMd;
	string primaryTopic;
	string[] alsoIn;
	string storeId = "personal";
	string machine;
	string harness = "antigravity";
	string model;
	string sourceSession;
	string sourceUrl;
	string createdAt;
	string a2uiJson;
	CommitInfo[] commits;
	long filesChanged;
	long additions;
	long deletions;
}

struct FileEntryResult
{
	string entryHash;
	string primaryTopic;
	bool existed;
}

FileEntryResult fileEntry(SqliteDb db, const ref FileEntryInput input) @trusted
{
	auto created = input.createdAt.strip().length ? input.createdAt.strip() : isoNow();
	auto machine = input.machine.strip().length ? normalizeSlug(input.machine) : localMachineName();
	auto harness = input.harness.strip().length ? normalizeSlug(input.harness) : "manual";
	auto primary = resolveTopicAlias(db, input.primaryTopic);
	auto hash = computeEntryHash(input.title, input.summary, input.bodyMd, primary, input.sourceSession, created);

	bool existed = false;
	auto chk = db.prepare("SELECT 1 FROM entries WHERE entry_hash = ?1 LIMIT 1;");
	chk.bind(1, hash);
	existed = chk.stepRow();
	chk.finalize();

	JSONValue blob;
	blob["entryHash"] = hash;
	blob["sourceSession"] = input.sourceSession;
	blob["machine"] = machine;
	blob["harness"] = harness;
	blob["model"] = input.model;
	blob["title"] = input.title.strip();
	blob["summary"] = input.summary.strip();
	blob["bodyMarkdown"] = input.bodyMd;
	blob["primaryTopic"] = primary;
	blob["sourceUrl"] = input.sourceUrl;
	blob["createdAt"] = created;
	blob["updatedAt"] = isoNow();

	JSONValue alt = JSONValue.emptyArray;
	foreach (a; input.alsoIn)
		if (a.strip().length)
			alt.array ~= JSONValue(resolveTopicAlias(db, a));
	blob["alsoIn"] = alt;

	JSONValue cs = JSONValue.emptyArray;
	if (input.commits.length > 0)
	{
		foreach (c; input.commits)
		{
			JSONValue jc;
			jc["sha"] = c.sha;
			jc["repo"] = c.repo;
			jc["message"] = c.message;
			jc["filesChanged"] = c.filesChanged;
			jc["additions"] = c.additions;
			jc["deletions"] = c.deletions;
			jc["url"] = c.url;
			cs.array ~= jc;
		}
	}
	else if (input.filesChanged > 0 || input.additions > 0 || input.deletions > 0)
	{
		JSONValue jc;
		jc["sha"] = hash.length >= 7 ? hash[0 .. 7] : "work";
		jc["repo"] = primary;
		jc["message"] = input.title.strip();
		jc["filesChanged"] = input.filesChanged;
		jc["additions"] = input.additions;
		jc["deletions"] = input.deletions;
		cs.array ~= jc;
	}
	blob["commits"] = cs;

	if (input.a2uiJson.strip().length)
		blob["a2ui_json"] = input.a2uiJson.strip();

	string outHash;
	auto targetStore = input.storeId.strip().length ? normalizeSlug(input.storeId) : "personal";
	importEntryBlob(db, blob, targetStore, outHash);

	// Auto-push to folder store if configured
	EntryRecord saved;
	if (getEntryByHash(db, hash, saved))
	{
		foreach (ref s; loadStores())
		{
			if (s.id == targetStore && s.backend == "folder")
				pushEntryToFolderStore(s, saved);
		}
	}

	return FileEntryResult(hash, primary, existed);
}

/// Infer canonical <scope>/<project>/<topic> from a workspace path or title.
string inferTopicFromSession(string workspace, string title, string harness) @trusted
{
	auto lowerW = workspace.toLower();
	if (lowerW.canFind("dev-centr"))
	{
		auto idx = lowerW.indexOf("dev-centr");
		auto rest = workspace[idx + "dev-centr".length .. $];
		foreach (seg; rest.split(['\\', '/']))
		{
			if (seg.strip().length)
				return normalizeTopicPath("dev-centr/" ~ seg ~ "/sessions");
		}
		return "dev-centr/_workspace/sessions";
	}
	if (lowerW.canFind("dlang-supplemental"))
	{
		auto idx = lowerW.indexOf("dlang-supplemental");
		auto rest = workspace[idx + "dlang-supplemental".length .. $];
		foreach (seg; rest.split(['\\', '/']))
		{
			if (seg.strip().length)
				return normalizeTopicPath("dlang-supplemental/" ~ seg ~ "/sessions");
		}
		return "dlang-supplemental/_workspace/sessions";
	}
	if (lowerW.canFind("desktop-tooling"))
		return "desktop-tooling/_workspace/sessions";
	if (lowerW.canFind("hci-nerdz"))
		return "hci-nerdz/_workspace/sessions";

	auto lt = title.toLower();
	if (lt.canFind("rundock")) return "dev-centr/rundock/sessions";
	if (lt.canFind("vibrato")) return "dev-centr/vibrato/sessions";
	if (lt.canFind("chat atlas") || lt.canFind("chat-atlas")) return "dev-centr/chat-atlas/sessions";
	if (lt.canFind("notorious")) return "desktop-tooling/notorious/sessions";
	if (lt.canFind("dui") || lt.canFind("dew") || lt.canFind("tgc")) return "dlang-supplemental/dui/sessions";
	if (lt.canFind("antora")) return "antora-supplemental/docs/sessions";
	if (lt.canFind("pathman")) return "dev-centr/pathman/sessions";
	if (lt.canFind("jobtangent")) return "amdphreak/jobtangent/sessions";
	return normalizeTopicPath("personal/" ~ (harness.length ? harness : "agent") ~ "/sessions");
}

struct IngestSummary
{
	bool ok;
	long imported;
	long skipped;
	string source;
	string message;
}

IngestSummary ingestFromChatAtlas(SqliteDb db, int sinceDays = 14, string storeId = "personal") @trusted
{
	IngestSummary sum;
	sum.source = "chat-atlas";

	// Try reading Chat Atlas SQLite directly first (read-only/snapshot, zero process churn)
	version (Windows)
		auto caDir = buildPath(environment.get("LOCALAPPDATA", ""), "DevCentr", "ChatAtlas");
	else
		auto caDir = buildPath(environment.get("HOME", "."), ".local", "share", "devcentr", "chat-atlas");

	string[] dbCands = [
		buildPath(caDir, "index.db"),
		buildPath(caDir, "chat-atlas.db"),
		buildPath(caDir, "catalog.db"),
	];

	string foundDb;
	foreach (c; dbCands)
	{
		if (exists(c))
		{
			foundDb = c;
			break;
		}
	}

	if (foundDb.length)
	{
		try
		{
			auto caDb = SqliteDb.openForeignReadOnly(foundDb);
			scope (exit) caDb.close();

			import std.datetime.systime : Clock;
			long cutoff = Clock.currTime.toUnixTime!long() - (cast(long) sinceDays * 86400L);

			auto st = caDb.prepare(
				"SELECT session_id, harness, workspace, title, updated_at, source_path FROM sessions "
				~ "WHERE updated_at >= ?1 ORDER BY updated_at DESC LIMIT 80;"
			);
			st.bindLong(1, cutoff);
			while (st.stepRow())
			{
				auto sid = st.colText(0);
				auto harness = st.colText(1);
				auto workspace = st.colText(2);
				auto title = st.colText(3).strip();
				auto upd = st.colLong(4);
				auto srcPath = st.colText(5);

				if (!title.length) title = "Session " ~ sid;
				if (title.startsWith("<USER_REQUEST>"))
				{
					title = title["<USER_REQUEST>".length .. $].strip();
					auto end = title.indexOf("</USER_REQUEST>");
					if (end >= 0) title = title[0 .. end].strip();
				}
				if (title.length > 110) title = title[0 .. 110] ~ "...";

				// Clean up angle-bracket timestamps from Cursor transcripts
				if (title.indexOf("<timestamp>") >= 0)
					title = "Cursor session (" ~ (sid.length > 16 ? sid[0 .. 16] : sid) ~ ")";

				auto createdIso = SysTime.fromUnixTime(upd).toUTC().toISOExtString();
				auto topic = inferTopicFromSession(workspace, title, harness);

				FileEntryInput inp;
				inp.title = title;
				inp.summary = "Imported from Chat Atlas (" ~ harness ~ ")"
					~ (workspace.length ? " in " ~ workspace : "") ~ ".";
				inp.bodyMd = "**Source session:** `" ~ sid ~ "`\n\n"
					~ (workspace.length ? "**Workspace:** `" ~ workspace ~ "`\n\n" : "")
					~ (srcPath.length ? "**Transcript:** `" ~ srcPath ~ "`\n" : "");
				inp.primaryTopic = topic;
				inp.storeId = storeId;
				inp.harness = harness.length ? harness : "chat-atlas";
				inp.sourceSession = sid;
				inp.createdAt = createdIso;
				auto res = fileEntry(db, inp);
				if (res.existed) sum.skipped++;
				else sum.imported++;
			}
			st.finalize();
			sum.ok = true;
			sum.message = "Imported from Chat Atlas SQLite (" ~ foundDb ~ ").";
			return sum;
		}
		catch (Exception e)
		{
			sum.message = "Chat Atlas DB read failed, falling back to CLI: " ~ e.msg;
		}
	}

	// Fallback: invoke chat-atlas CLI --json
	auto res = execute(
		["chat-atlas", "search", " ", "--since", sinceDays.to!string ~ "d", "--limit", "40", "--json"],
		null,
		Config.suppressConsole,
	);
	if (res.status != 0)
	{
		sum.ok = false;
		sum.message = "Could not query chat-atlas CLI: " ~ res.output.strip();
		return sum;
	}
	try
	{
		auto arr = parseJSON(res.output);
		if (arr.type == JSONType.array)
		{
			foreach (item; arr.array)
			{
				if (item.type != JSONType.object) continue;
				string gs(string k) { return (k in item && item[k].type == JSONType.string) ? item[k].str : ""; }
				auto sid = gs("session_id");
				auto harness = gs("harness");
				auto title = gs("title");
				auto snippet = gs("snippet");
				auto ws = gs("workspace");
				if (!title.length) title = sid;
				FileEntryInput inp;
				inp.title = title;
				inp.summary = snippet;
				inp.bodyMd = snippet;
				inp.primaryTopic = inferTopicFromSession(ws, title, harness);
				inp.storeId = storeId;
				inp.harness = harness;
				inp.sourceSession = sid;
				auto f = fileEntry(db, inp);
				if (f.existed) sum.skipped++;
				else sum.imported++;
			}
		}
		sum.ok = true;
		sum.message = "Imported from chat-atlas CLI.";
	}
	catch (Exception e)
	{
		sum.ok = false;
		sum.message = "Failed to parse chat-atlas JSON: " ~ e.msg;
	}
	return sum;
}

private bool startsWith(const(char)[] s, const(char)[] prefix) @nogc nothrow pure
{
	return s.length >= prefix.length && s[0 .. prefix.length] == prefix;
}
