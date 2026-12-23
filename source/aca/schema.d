/// Core data model, SHA-256 content-addressed deduplication, topic hierarchy
/// normalization/concretization, multi-lens tree builder, and analytics queries.
module aca.schema;

import std.algorithm : canFind, map, max, min, sort;
import std.array : appender, array, join, split;
import std.conv : to;
import std.datetime.systime : Clock, SysTime;
import std.digest.sha : sha256Of, toHexString;
import std.file : exists, mkdirRecurse;
import std.json;
import std.path : buildPath, expandTilde;
import std.process : environment;
import std.string : indexOf, strip, toLower;

import aca.sqlite_dyn;

enum int MAX_TOPIC_DEPTH = 6;
enum int CONCRETE_THRESHOLD = 3;

struct CommitInfo
{
	string sha;
	string repo;
	string message;
	long filesChanged;
	long additions;
	long deletions;
	string url;
}

struct EntryRecord
{
	string entryHash;
	string sourceSession;
	string machine;
	string harness;
	string model;
	string title;
	string summary;
	string bodyMd;
	string primaryTopic;
	string[] alsoIn;
	string a2uiJson;
	string sourceUrl;
	string createdAt;
	string updatedAt;
	bool viewed;
	string[] storeIds;
	CommitInfo[] commits;
	long filesChanged;
	long additions;
	long deletions;
}

struct TopicRecord
{
	string path;
	string parentPath;
	string scope_;
	string project;
	string slug;
	string status; // "emerging" | "concreted"
	bool pinned;
	string[] aliases;
	string description;
	string createdAt;
	string concretedAt;
	long entryCount;
	long unviewedCount;
}

struct TreeNode
{
	string path;
	string label;
	string status;
	bool pinned;
	long count;
	long unviewed;
	TreeNode[] children;
}

/// Pure @nogc check whether a character is allowed inside a normalized topic slug.
@nogc nothrow pure bool isSlugChar(char c)
{
	return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_';
}

/// Pure @nogc check whether a store level string is valid.
@nogc nothrow pure bool isValidStoreLevel(const(char)[] level)
{
	return level == "personal" || level == "org" || level == "team" || level == "domain";
}

/// Pure @nogc check whether a store backend string is valid.
@nogc nothrow pure bool isValidStoreBackend(const(char)[] backend)
{
	return backend == "local" || backend == "folder" || backend == "gdrive" || backend == "http";
}

/// Pure @nogc check whether a lens name is valid.
@nogc nothrow pure bool isValidLens(const(char)[] lens)
{
	return lens == "topic" || lens == "harness" || lens == "machine";
}

string isoNow() @trusted
{
	return Clock.currTime.toUTC().toISOExtString();
}

string epochDateUtc(SysTime t) @trusted
{
	auto u = t.toUTC();
	auto s = u.toISOExtString();
	return s.length >= 10 ? s[0 .. 10] : s;
}

string localMachineName() @trusted
{
	version (Windows)
		auto m = environment.get("COMPUTERNAME", "");
	else
		auto m = environment.get("HOSTNAME", "");
	if (!m.length)
		m = "local-machine";
	return normalizeSlug(m);
}

string defaultDataDir() @trusted
{
	auto over = environment.get("ACA_DATA_DIR", "");
	if (over.length)
		return over;
	version (Windows)
	{
		auto lad = environment.get("LOCALAPPDATA", "");
		if (!lad.length)
			lad = buildPath(environment.get("USERPROFILE", "."), "AppData", "Local");
		return buildPath(lad, "DevCentr", "AgentChatAggregator");
	}
	else version (OSX)
	{
		return buildPath(expandTilde("~"), "Library", "Application Support", "DevCentr", "AgentChatAggregator");
	}
	else
	{
		auto xdg = environment.get("XDG_DATA_HOME", buildPath(expandTilde("~"), ".local", "share"));
		return buildPath(xdg, "devcentr", "agent-chat-aggregator");
	}
}

string ensureDataDir() @trusted
{
	auto d = defaultDataDir();
	if (!exists(d))
		mkdirRecurse(d);
	return d;
}

string defaultDbPath() @trusted
{
	return buildPath(ensureDataDir(), "aggregator.db");
}

string normalizeSlug(string raw) @trusted
{
	auto ap = appender!string();
	bool lastDash = true;
	foreach (char c; raw.toLower().strip())
	{
		if (isSlugChar(c))
		{
			ap.put(c);
			lastDash = false;
		}
		else if (!lastDash && (c == ' ' || c == '-' || c == '.' || c == ':' || c == '\\'))
		{
			ap.put('-');
			lastDash = true;
		}
	}
	auto res = ap.data;
	while (res.length && res[$ - 1] == '-')
		res = res[0 .. $ - 1];
	while (res.length && res[0] == '-')
		res = res[1 .. $];
	return res.length ? res : "general";
}

/// Normalize a hierarchical topic path into lowercase kebab-case segments (max depth 6).
string normalizeTopicPath(string raw) @trusted
{
	string[] parts;
	auto unified = raw.strip();
	auto ap = appender!string();
	foreach (char c; unified)
		ap.put(c == '\\' ? '/' : c);
	foreach (seg; ap.data.split('/'))
	{
		auto s = seg.strip();
		if (!s.length)
			continue;
		parts ~= normalizeSlug(s);
		if (parts.length >= MAX_TOPIC_DEPTH)
			break;
	}
	if (parts.length == 0)
		return "personal/_workspace/general";
	if (parts.length == 1)
		return parts[0] ~ "/_workspace";
	return parts.join("/");
}

string parentTopicOf(string path) @trusted
{
	auto idx = path.length;
	foreach_reverse (i, char c; path)
	{
		if (c == '/')
		{
			idx = i;
			break;
		}
	}
	return idx < path.length ? path[0 .. idx] : "";
}

string lastSegmentOf(string path) @trusted
{
	foreach_reverse (i, char c; path)
	{
		if (c == '/')
			return path[i + 1 .. $];
	}
	return path;
}

/// Compute canonical SHA-256 hash so identical entries filed from multiple machines/stores deduplicate.
string computeEntryHash(
	string title,
	string summary,
	string bodyMd,
	string primaryTopic,
	string sourceSession,
	string createdAtDate,
) @trusted
{
	auto canon = title.strip() ~ "\n"
		~ summary.strip() ~ "\n"
		~ bodyMd.strip() ~ "\n"
		~ normalizeTopicPath(primaryTopic) ~ "\n"
		~ sourceSession.strip() ~ "\n"
		~ (createdAtDate.length >= 10 ? createdAtDate[0 .. 10] : createdAtDate);
	auto digest = sha256Of(cast(const(ubyte)[]) canon);
	return toHexString(digest).idup.toLower();
}

void initSchema(SqliteDb db) @trusted
{
	db.exec("PRAGMA journal_mode=WAL;");
	db.exec("PRAGMA foreign_keys=ON;");
	db.exec(`
		CREATE TABLE IF NOT EXISTS entries (
			entry_hash     TEXT PRIMARY KEY,
			source_session TEXT NOT NULL DEFAULT '',
			machine        TEXT NOT NULL DEFAULT '',
			harness        TEXT NOT NULL DEFAULT '',
			model          TEXT NOT NULL DEFAULT '',
			title          TEXT NOT NULL,
			summary        TEXT NOT NULL DEFAULT '',
			body_md        TEXT NOT NULL DEFAULT '',
			primary_topic  TEXT NOT NULL,
			a2ui_json      TEXT NOT NULL DEFAULT '',
			source_url     TEXT NOT NULL DEFAULT '',
			created_at     TEXT NOT NULL,
			updated_at     TEXT NOT NULL
		);

		CREATE TABLE IF NOT EXISTS entry_memberships (
			entry_hash         TEXT NOT NULL,
			store_id           TEXT NOT NULL,
			primary_topic_path TEXT NOT NULL,
			ingested_at        TEXT NOT NULL,
			UNIQUE(entry_hash, store_id)
		);

		CREATE TABLE IF NOT EXISTS entry_topic_links (
			entry_hash TEXT NOT NULL,
			topic_path TEXT NOT NULL,
			is_primary INTEGER NOT NULL DEFAULT 0,
			UNIQUE(entry_hash, topic_path)
		);

		CREATE TABLE IF NOT EXISTS entry_commits (
			entry_hash    TEXT NOT NULL,
			sha           TEXT NOT NULL,
			repo          TEXT NOT NULL DEFAULT '',
			message       TEXT NOT NULL DEFAULT '',
			files_changed INTEGER NOT NULL DEFAULT 0,
			additions     INTEGER NOT NULL DEFAULT 0,
			deletions     INTEGER NOT NULL DEFAULT 0,
			url           TEXT NOT NULL DEFAULT '',
			UNIQUE(entry_hash, sha, repo)
		);

		CREATE TABLE IF NOT EXISTS entry_views (
			entry_hash TEXT PRIMARY KEY,
			viewed_at  TEXT NOT NULL,
			viewer_id  TEXT NOT NULL DEFAULT 'local'
		);

		CREATE TABLE IF NOT EXISTS topics (
			path         TEXT PRIMARY KEY,
			parent_path  TEXT NOT NULL DEFAULT '',
			scope        TEXT NOT NULL DEFAULT '',
			project      TEXT NOT NULL DEFAULT '',
			slug         TEXT NOT NULL DEFAULT '',
			status       TEXT NOT NULL DEFAULT 'emerging',
			pinned       INTEGER NOT NULL DEFAULT 0,
			aliases_json TEXT NOT NULL DEFAULT '[]',
			description  TEXT NOT NULL DEFAULT '',
			created_at   TEXT NOT NULL,
			concreted_at TEXT NOT NULL DEFAULT ''
		);

		CREATE INDEX IF NOT EXISTS idx_entries_created ON entries(created_at DESC);
		CREATE INDEX IF NOT EXISTS idx_memberships_store ON entry_memberships(store_id);
		CREATE INDEX IF NOT EXISTS idx_topic_links_topic ON entry_topic_links(topic_path);

		CREATE VIRTUAL TABLE IF NOT EXISTS entries_fts USING fts5(
			entry_hash UNINDEXED,
			title,
			summary,
			body_md,
			primary_topic,
			harness,
			machine
		);
	`);
}

/// Resolve an incoming topic path through any stored topic aliases.
string resolveTopicAlias(SqliteDb db, string rawPath) @trusted
{
	auto norm = normalizeTopicPath(rawPath);
	auto st = db.prepare("SELECT path, aliases_json FROM topics WHERE aliases_json != '[]';");
	scope (exit) st.finalize();
	while (st.stepRow())
	{
		auto canonical = st.colText(0);
		auto aJson = st.colText(1);
		try
		{
			auto arr = parseJSON(aJson);
			if (arr.type == JSONType.array)
			{
				foreach (item; arr.array)
				{
					if (item.type == JSONType.string && normalizeTopicPath(item.str) == norm)
						return canonical;
				}
			}
		}
		catch (Exception)
		{
		}
	}
	return norm;
}

/// Ensure the topic and all of its ancestor prefixes exist, auto-promoting to concreted at >= 3 entries.
void ensureTopicChain(SqliteDb db, string normalizedPath, string nowIso) @trusted
{
	auto parts = normalizedPath.split('/');
	string accum;
	foreach (i, seg; parts)
	{
		accum = i == 0 ? seg : accum ~ "/" ~ seg;
		auto parent = i == 0 ? "" : parentTopicOf(accum);
		auto scope_ = parts[0];
		auto project = parts.length > 1 && i >= 1 ? parts[1] : "";
		auto ins = db.prepare(
			"INSERT OR IGNORE INTO topics(path, parent_path, scope, project, slug, status, pinned, aliases_json, description, created_at, concreted_at) "
			~ "VALUES (?1, ?2, ?3, ?4, ?5, 'emerging', 0, '[]', '', ?6, '');"
		);
		ins.bind(1, accum);
		ins.bind(2, parent);
		ins.bind(3, scope_);
		ins.bind(4, project);
		ins.bind(5, seg);
		ins.bind(6, nowIso);
		ins.stepDone();
		ins.finalize();
	}

	// Promote topics that hit CONCRETE_THRESHOLD distinct entries
	auto cnt = db.prepare(
		"SELECT COUNT(DISTINCT entry_hash) FROM entry_topic_links WHERE topic_path = ?1 OR topic_path LIKE ?2;"
	);
	cnt.bind(1, normalizedPath);
	cnt.bind(2, normalizedPath ~ "/%");
	long n = 0;
	if (cnt.stepRow())
		n = cnt.colLong(0);
	cnt.finalize();
	if (n >= CONCRETE_THRESHOLD)
	{
		auto up = db.prepare(
			"UPDATE topics SET status = 'concreted', concreted_at = CASE WHEN concreted_at = '' THEN ?2 ELSE concreted_at END WHERE path = ?1;"
		);
		up.bind(1, normalizedPath);
		up.bind(2, nowIso);
		up.stepDone();
		up.finalize();
	}
}

void concreteTopic(SqliteDb db, string rawPath, bool pin, string addAlias = "", string description = "") @trusted
{
	auto norm = normalizeTopicPath(rawPath);
	auto now = isoNow();
	ensureTopicChain(db, norm, now);

	string aliasesJson = "[]";
	auto q = db.prepare("SELECT aliases_json, description FROM topics WHERE path = ?1;");
	q.bind(1, norm);
	string existingDesc;
	if (q.stepRow())
	{
		aliasesJson = q.colText(0);
		existingDesc = q.colText(1);
	}
	q.finalize();

	if (addAlias.strip().length)
	{
		JSONValue arr;
		try
			arr = parseJSON(aliasesJson);
		catch (Exception)
			arr = JSONValue.emptyArray;
		if (arr.type != JSONType.array)
			arr = JSONValue.emptyArray;
		auto normAlias = normalizeTopicPath(addAlias);
		bool found;
		foreach (it; arr.array)
			if (it.type == JSONType.string && it.str == normAlias)
				found = true;
		if (!found)
			arr.array ~= JSONValue(normAlias);
		aliasesJson = arr.toString();
	}

	auto up = db.prepare(
		"UPDATE topics SET status = 'concreted', pinned = ?2, aliases_json = ?3, description = ?4, "
		~ "concreted_at = CASE WHEN concreted_at = '' THEN ?5 ELSE concreted_at END WHERE path = ?1;"
	);
	up.bind(1, norm);
	up.bindLong(2, pin ? 1 : 0);
	up.bind(3, aliasesJson);
	up.bind(4, description.strip().length ? description.strip() : existingDesc);
	up.bind(5, now);
	up.stepDone();
	up.finalize();
}

void mergeTopics(SqliteDb db, string fromRaw, string intoRaw) @trusted
{
	auto fromPath = normalizeTopicPath(fromRaw);
	auto intoPath = normalizeTopicPath(intoRaw);
	if (fromPath == intoPath)
		return;
	auto now = isoNow();
	ensureTopicChain(db, intoPath, now);

	// Re-point primary_topic on entries
	auto u1 = db.prepare("UPDATE entries SET primary_topic = ?2 WHERE primary_topic = ?1;");
	u1.bind(1, fromPath);
	u1.bind(2, intoPath);
	u1.stepDone();
	u1.finalize();

	// Re-point memberships
	auto u2 = db.prepare("UPDATE entry_memberships SET primary_topic_path = ?2 WHERE primary_topic_path = ?1;");
	u2.bind(1, fromPath);
	u2.bind(2, intoPath);
	u2.stepDone();
	u2.finalize();

	// Re-point topic links (avoid UNIQUE collisions)
	auto u3 = db.prepare(
		"INSERT OR IGNORE INTO entry_topic_links(entry_hash, topic_path, is_primary) "
		~ "SELECT entry_hash, ?2, is_primary FROM entry_topic_links WHERE topic_path = ?1;"
	);
	u3.bind(1, fromPath);
	u3.bind(2, intoPath);
	u3.stepDone();
	u3.finalize();

	auto d1 = db.prepare("DELETE FROM entry_topic_links WHERE topic_path = ?1;");
	d1.bind(1, fromPath);
	d1.stepDone();
	d1.finalize();

	concreteTopic(db, intoPath, true, fromPath);
}

void markEntryViewed(SqliteDb db, string entryHash, bool viewed, string viewerId = "local") @trusted
{
	if (viewed)
	{
		auto ins = db.prepare(
			"INSERT OR REPLACE INTO entry_views(entry_hash, viewed_at, viewer_id) VALUES (?1, ?2, ?3);"
		);
		ins.bind(1, entryHash);
		ins.bind(2, isoNow());
		ins.bind(3, viewerId);
		ins.stepDone();
		ins.finalize();
	}
	else
	{
		auto del = db.prepare("DELETE FROM entry_views WHERE entry_hash = ?1;");
		del.bind(1, entryHash);
		del.stepDone();
		del.finalize();
	}
}

long markTopicViewed(SqliteDb db, string topicPath, string viewerId = "local") @trusted
{
	auto norm = normalizeTopicPath(topicPath);
	auto now = isoNow();
	auto ins = db.prepare(
		"INSERT OR REPLACE INTO entry_views(entry_hash, viewed_at, viewer_id) "
		~ "SELECT DISTINCT entry_hash, ?2, ?3 FROM entry_topic_links WHERE topic_path = ?1 OR topic_path LIKE ?4;"
	);
	ins.bind(1, norm);
	ins.bind(2, now);
	ins.bind(3, viewerId);
	ins.bind(4, norm ~ "/%");
	ins.stepDone();
	ins.finalize();
	return 1;
}

private string buildInClause(const(string)[] storeIds) @trusted
{
	if (storeIds.length == 0)
		return "";
	auto ap = appender!string();
	foreach (i, _; storeIds)
	{
		if (i > 0)
			ap.put(',');
		ap.put('?');
		ap.put((i + 1).to!string);
	}
	return ap.data;
}

private string storeFilterSql(const(string)[] storeIds, string hashCol = "e.entry_hash") @trusted
{
	if (storeIds.length == 0)
		return "1=1";
	auto ap = appender!string();
	ap.put(hashCol ~ " IN (SELECT entry_hash FROM entry_memberships WHERE store_id IN (");
	foreach (i, sid; storeIds)
	{
		if (i > 0)
			ap.put(',');
		// Escape single quotes defensively
		ap.put('\'');
		foreach (char c; sid)
		{
			if (c == '\'')
				ap.put("''");
			else
				ap.put(c);
		}
		ap.put('\'');
	}
	ap.put("))");
	return ap.data;
}

EntryRecord[] queryEntries(
	SqliteDb db,
	const(string)[] storeIds,
	string topicPrefix = "",
	string lens = "topic",
	string search = "",
	bool unviewedOnly = false,
	int limit = 100,
) @trusted
{
	auto whereParts = [storeFilterSql(storeIds, "e.entry_hash")];
	if (topicPrefix.length)
	{
		auto esc = topicPrefix.strip();
		auto lit = esc;
		if (lens == "harness")
		{
			auto segs = esc.split('/');
			if (segs.length >= 1 && segs[0].length)
				whereParts ~= "e.harness = '" ~ sqlEscape(segs[0]) ~ "'";
			if (segs.length >= 2 && segs[1].length)
				whereParts ~= "(e.primary_topic = '" ~ sqlEscape(segs[1]) ~ "' OR e.primary_topic LIKE '" ~ sqlEscape(segs[1]) ~ "/%')";
			if (segs.length >= 3 && segs[2].length)
				whereParts ~= "(e.primary_topic = '" ~ sqlEscape(segs[1] ~ "/" ~ segs[2]) ~ "' OR e.primary_topic LIKE '" ~ sqlEscape(segs[1] ~ "/" ~ segs[2]) ~ "/%')";
		}
		else if (lens == "machine")
		{
			auto segs = esc.split('/');
			if (segs.length >= 1 && segs[0].length)
				whereParts ~= "e.machine = '" ~ sqlEscape(segs[0]) ~ "'";
			if (segs.length >= 2 && segs[1].length)
				whereParts ~= "e.harness = '" ~ sqlEscape(segs[1]) ~ "'";
			if (segs.length >= 3 && segs[2].length)
				whereParts ~= "(e.primary_topic LIKE '%/" ~ sqlEscape(segs[2]) ~ "%' OR e.primary_topic = '" ~ sqlEscape(segs[2]) ~ "')";
		}
		else
		{
			auto norm = normalizeTopicPath(lit);
			whereParts ~= "e.entry_hash IN (SELECT entry_hash FROM entry_topic_links WHERE topic_path = '"
				~ sqlEscape(norm) ~ "' OR topic_path LIKE '" ~ sqlEscape(norm) ~ "/%')";
		}
	}
	if (unviewedOnly)
		whereParts ~= "v.entry_hash IS NULL";
	if (search.strip().length)
	{
		auto q = sqlEscape(search.strip());
		whereParts ~= "(e.title LIKE '%" ~ q ~ "%' OR e.summary LIKE '%" ~ q ~ "%' OR e.body_md LIKE '%" ~ q
			~ "%' OR e.primary_topic LIKE '%" ~ q ~ "%' OR e.harness LIKE '%" ~ q ~ "%')";
	}

	auto sql =
		"SELECT e.entry_hash, e.source_session, e.machine, e.harness, e.model, e.title, e.summary, e.body_md, "
		~ "e.primary_topic, e.a2ui_json, e.source_url, e.created_at, e.updated_at, "
		~ "CASE WHEN v.entry_hash IS NULL THEN 0 ELSE 1 END "
		~ "FROM entries e LEFT JOIN entry_views v ON v.entry_hash = e.entry_hash "
		~ "WHERE " ~ whereParts.join(" AND ")
		~ " ORDER BY e.created_at DESC LIMIT " ~ limit.to!string ~ ";";

	EntryRecord[] list;
	auto st = db.prepare(sql);
	scope (exit) st.finalize();
	while (st.stepRow())
	{
		EntryRecord r;
		r.entryHash = st.colText(0);
		r.sourceSession = st.colText(1);
		r.machine = st.colText(2);
		r.harness = st.colText(3);
		r.model = st.colText(4);
		r.title = st.colText(5);
		r.summary = st.colText(6);
		r.bodyMd = st.colText(7);
		r.primaryTopic = st.colText(8);
		r.a2uiJson = st.colText(9);
		r.sourceUrl = st.colText(10);
		r.createdAt = st.colText(11);
		r.updatedAt = st.colText(12);
		r.viewed = st.colLong(13) != 0;
		list ~= r;
	}

	foreach (ref r; list)
		hydrateEntryRelations(db, r);
	return list;
}

bool getEntryByHash(SqliteDb db, string entryHash, out EntryRecord r) @trusted
{
	auto st = db.prepare(
		"SELECT e.entry_hash, e.source_session, e.machine, e.harness, e.model, e.title, e.summary, e.body_md, "
		~ "e.primary_topic, e.a2ui_json, e.source_url, e.created_at, e.updated_at, "
		~ "CASE WHEN v.entry_hash IS NULL THEN 0 ELSE 1 END "
		~ "FROM entries e LEFT JOIN entry_views v ON v.entry_hash = e.entry_hash "
		~ "WHERE e.entry_hash = ?1 OR e.entry_hash LIKE ?2 LIMIT 1;"
	);
	scope (exit) st.finalize();
	st.bind(1, entryHash);
	st.bind(2, entryHash ~ "%");
	if (!st.stepRow())
		return false;
	r.entryHash = st.colText(0);
	r.sourceSession = st.colText(1);
	r.machine = st.colText(2);
	r.harness = st.colText(3);
	r.model = st.colText(4);
	r.title = st.colText(5);
	r.summary = st.colText(6);
	r.bodyMd = st.colText(7);
	r.primaryTopic = st.colText(8);
	r.a2uiJson = st.colText(9);
	r.sourceUrl = st.colText(10);
	r.createdAt = st.colText(11);
	r.updatedAt = st.colText(12);
	r.viewed = st.colLong(13) != 0;
	hydrateEntryRelations(db, r);
	return true;
}

private void hydrateEntryRelations(SqliteDb db, ref EntryRecord r) @trusted
{
	auto tl = db.prepare("SELECT topic_path FROM entry_topic_links WHERE entry_hash = ?1 AND is_primary = 0 ORDER BY topic_path;");
	tl.bind(1, r.entryHash);
	while (tl.stepRow())
		r.alsoIn ~= tl.colText(0);
	tl.finalize();

	auto sm = db.prepare("SELECT DISTINCT store_id FROM entry_memberships WHERE entry_hash = ?1 ORDER BY store_id;");
	sm.bind(1, r.entryHash);
	while (sm.stepRow())
		r.storeIds ~= sm.colText(0);
	sm.finalize();

	auto cm = db.prepare(
		"SELECT sha, repo, message, files_changed, additions, deletions, url FROM entry_commits WHERE entry_hash = ?1;"
	);
	cm.bind(1, r.entryHash);
	while (cm.stepRow())
	{
		CommitInfo c;
		c.sha = cm.colText(0);
		c.repo = cm.colText(1);
		c.message = cm.colText(2);
		c.filesChanged = cm.colLong(3);
		c.additions = cm.colLong(4);
		c.deletions = cm.colLong(5);
		c.url = cm.colText(6);
		r.filesChanged += c.filesChanged;
		r.additions += c.additions;
		r.deletions += c.deletions;
		r.commits ~= c;
	}
	cm.finalize();
}

string sqlEscape(string s) @trusted
{
	auto ap = appender!string();
	foreach (char c; s)
	{
		if (c == '\'')
			ap.put("''");
		else
			ap.put(c);
	}
	return ap.data;
}

struct LensCounts
{
	long total;
	long unviewed;
}

/// Build the hierarchical navigation tree for any of the 3 preset lenses: topic | harness | machine.
TreeNode[] buildHierarchyTree(SqliteDb db, string lens, const(string)[] storeIds) @trusted
{
	auto entries = queryEntries(db, storeIds, "", "topic", "", false, 1000);

	// Load topic status metadata
	string[string] statusMap;
	bool[string] pinnedMap;
	auto ts = db.prepare("SELECT path, status, pinned FROM topics;");
	while (ts.stepRow())
	{
		statusMap[ts.colText(0)] = ts.colText(1);
		pinnedMap[ts.colText(0)] = ts.colLong(2) != 0;
	}
	ts.finalize();

	// Accumulate counts per node path (deduplicated per entry_hash)
	bool[string][string] seenEntry;
	bool[string][string] seenUnviewed;
	string[][string] childSet;
	string[] roots;
	bool[string] rootSeen;

	void recordPath(string fullPath, string entryHash, bool viewed)
	{
		auto parts = fullPath.split('/');
		string accum;
		foreach (i, seg; parts)
		{
			if (!seg.length)
				continue;
			string parent = accum;
			accum = accum.length ? accum ~ "/" ~ seg : seg;
			seenEntry[accum][entryHash] = true;
			if (!viewed)
				seenUnviewed[accum][entryHash] = true;
			if (parent.length == 0)
			{
				if (accum !in rootSeen)
				{
					rootSeen[accum] = true;
					roots ~= accum;
				}
			}
			else
			{
				bool has;
				if (parent in childSet)
					foreach (existing; childSet[parent])
						if (existing == accum)
							has = true;
				if (!has)
					childSet[parent] ~= accum;
			}
		}
	}

	foreach (ref e; entries)
	{
		if (lens == "harness")
		{
			auto tParts = e.primaryTopic.split('/');
			auto scope_ = tParts.length >= 1 ? tParts[0] : "unknown";
			auto project = tParts.length >= 2 ? tParts[1] : "_workspace";
			auto h = e.harness.length ? e.harness : "unknown";
			recordPath(h ~ "/" ~ scope_ ~ "/" ~ project, e.entryHash, e.viewed);
		}
		else if (lens == "machine")
		{
			auto tParts = e.primaryTopic.split('/');
			auto project = tParts.length >= 2 ? tParts[1] : (tParts.length >= 1 ? tParts[0] : "_workspace");
			auto m = e.machine.length ? e.machine : "local";
			auto h = e.harness.length ? e.harness : "unknown";
			recordPath(m ~ "/" ~ h ~ "/" ~ project, e.entryHash, e.viewed);
		}
		else
		{
			recordPath(e.primaryTopic, e.entryHash, e.viewed);
			foreach (alt; e.alsoIn)
				recordPath(alt, e.entryHash, e.viewed);
		}
	}

	TreeNode buildNode(string path)
	{
		TreeNode n;
		n.path = path;
		n.label = lastSegmentOf(path);
		n.status = (path in statusMap) ? statusMap[path] : "emerging";
		n.pinned = (path in pinnedMap) ? pinnedMap[path] : false;
		n.count = (path in seenEntry) ? cast(long) seenEntry[path].length : 0;
		n.unviewed = (path in seenUnviewed) ? cast(long) seenUnviewed[path].length : 0;
		if (path in childSet)
		{
			auto kids = childSet[path].dup;
			kids.sort();
			foreach (kp; kids)
				n.children ~= buildNode(kp);
		}
		return n;
	}

	roots.sort();
	TreeNode[] outNodes;
	foreach (rp; roots)
		outNodes ~= buildNode(rp);
	return outNodes;
}

JSONValue treeNodeToJson(const ref TreeNode n) @trusted
{
	JSONValue j;
	j["path"] = n.path;
	j["label"] = n.label;
	j["status"] = n.status;
	j["pinned"] = n.pinned;
	j["count"] = n.count;
	j["unviewed"] = n.unviewed;
	JSONValue kids = JSONValue.emptyArray;
	foreach (ref c; n.children)
		kids.array ~= treeNodeToJson(c);
	j["children"] = kids;
	return j;
}

JSONValue entryToJson(const ref EntryRecord r) @trusted
{
	JSONValue j;
	j["entryHash"] = r.entryHash;
	j["sourceSession"] = r.sourceSession;
	j["machine"] = r.machine;
	j["harness"] = r.harness;
	j["model"] = r.model;
	j["title"] = r.title;
	j["summary"] = r.summary;
	j["bodyMarkdown"] = r.bodyMd;
	j["primaryTopic"] = r.primaryTopic;
	j["sourceUrl"] = r.sourceUrl;
	j["createdAt"] = r.createdAt;
	j["updatedAt"] = r.updatedAt;
	j["viewed"] = r.viewed;
	j["filesChanged"] = r.filesChanged;
	j["additions"] = r.additions;
	j["deletions"] = r.deletions;

	JSONValue alt = JSONValue.emptyArray;
	foreach (a; r.alsoIn)
		alt.array ~= JSONValue(a);
	j["alsoIn"] = alt;

	JSONValue sb = JSONValue.emptyArray;
	foreach (s; r.storeIds)
		sb.array ~= JSONValue(s);
	j["storeBadges"] = sb;

	JSONValue cs = JSONValue.emptyArray;
	foreach (c; r.commits)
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
	j["commits"] = cs;

	if (r.a2uiJson.length)
	{
		try
			j["nestedSurface"] = parseJSON(r.a2uiJson);
		catch (Exception)
		{
		}
	}
	return j;
}

TopicRecord[] listTopics(SqliteDb db, const(string)[] storeIds) @trusted
{
	auto filt = storeFilterSql(storeIds, "tl.entry_hash");
	auto sql =
		"SELECT t.path, t.parent_path, t.scope, t.project, t.slug, t.status, t.pinned, t.aliases_json, t.description, "
		~ "t.created_at, t.concreted_at, "
		~ "(SELECT COUNT(DISTINCT tl.entry_hash) FROM entry_topic_links tl WHERE (tl.topic_path = t.path OR tl.topic_path LIKE t.path || '/%') AND " ~ filt ~ "), "
		~ "(SELECT COUNT(DISTINCT tl.entry_hash) FROM entry_topic_links tl LEFT JOIN entry_views v ON v.entry_hash = tl.entry_hash "
		~ " WHERE v.entry_hash IS NULL AND (tl.topic_path = t.path OR tl.topic_path LIKE t.path || '/%') AND " ~ filt ~ ") "
		~ "FROM topics t ORDER BY t.path;";

	TopicRecord[] list;
	auto st = db.prepare(sql);
	scope (exit) st.finalize();
	while (st.stepRow())
	{
		TopicRecord t;
		t.path = st.colText(0);
		t.parentPath = st.colText(1);
		t.scope_ = st.colText(2);
		t.project = st.colText(3);
		t.slug = st.colText(4);
		t.status = st.colText(5);
		t.pinned = st.colLong(6) != 0;
		t.description = st.colText(8);
		t.createdAt = st.colText(9);
		t.concretedAt = st.colText(10);
		t.entryCount = st.colLong(11);
		t.unviewedCount = st.colLong(12);
		try
		{
			auto arr = parseJSON(st.colText(7));
			if (arr.type == JSONType.array)
				foreach (it; arr.array)
					if (it.type == JSONType.string)
						t.aliases ~= it.str;
		}
		catch (Exception)
		{
		}
		list ~= t;
	}
	return list;
}

JSONValue computeAnalytics(SqliteDb db, const(string)[] storeIds, int days = 14) @trusted
{
	import core.time : dur;

	if (days < 1) days = 1;
	if (days > 90) days = 90;

	auto filt = storeFilterSql(storeIds, "e.entry_hash");
	long totalEntries = 0;
	long unviewedEntries = 0;
	long totalMemberships = 0;
	long totalCommits = 0;
	long unviewedCommits = 0;

	auto s1 = db.prepare("SELECT COUNT(DISTINCT e.entry_hash) FROM entries e WHERE " ~ filt ~ ";");
	if (s1.stepRow()) totalEntries = s1.colLong(0);
	s1.finalize();

	auto s2 = db.prepare(
		"SELECT COUNT(DISTINCT e.entry_hash) FROM entries e LEFT JOIN entry_views v ON v.entry_hash = e.entry_hash "
		~ "WHERE v.entry_hash IS NULL AND " ~ filt ~ ";"
	);
	if (s2.stepRow()) unviewedEntries = s2.colLong(0);
	s2.finalize();

	auto s3 = db.prepare("SELECT COUNT(*) FROM entry_memberships e WHERE " ~ filt ~ ";");
	if (s3.stepRow()) totalMemberships = s3.colLong(0);
	s3.finalize();

	auto s4 = db.prepare(
		"SELECT COUNT(DISTINCT c.sha || ':' || c.repo) FROM entry_commits c JOIN entries e ON e.entry_hash = c.entry_hash WHERE " ~ filt ~ ";"
	);
	if (s4.stepRow()) totalCommits = s4.colLong(0);
	s4.finalize();

	auto s5 = db.prepare(
		"SELECT COUNT(DISTINCT c.sha || ':' || c.repo) FROM entry_commits c JOIN entries e ON e.entry_hash = c.entry_hash "
		~ "LEFT JOIN entry_views v ON v.entry_hash = e.entry_hash WHERE v.entry_hash IS NULL AND " ~ filt ~ ";"
	);
	if (s5.stepRow()) unviewedCommits = s5.colLong(0);
	s5.finalize();

	long activeTopics = 0;
	long concretedTopics = 0;
	auto st = db.prepare("SELECT COUNT(*), SUM(CASE WHEN status='concreted' THEN 1 ELSE 0 END) FROM topics;");
	if (st.stepRow())
	{
		activeTopics = st.colLong(0);
		concretedTopics = st.colLong(1);
	}
	st.finalize();

	// Daily series (oldest -> newest)
	long[string] dayEntries;
	long[string] dayUnviewed;
	long[string] dayCommits;
	auto sd = db.prepare(
		"SELECT substr(e.created_at, 1, 10) AS d, COUNT(DISTINCT e.entry_hash), "
		~ "COUNT(DISTINCT CASE WHEN v.entry_hash IS NULL THEN e.entry_hash END) "
		~ "FROM entries e LEFT JOIN entry_views v ON v.entry_hash = e.entry_hash "
		~ "WHERE " ~ filt ~ " GROUP BY d;"
	);
	while (sd.stepRow())
	{
		auto d = sd.colText(0);
		dayEntries[d] = sd.colLong(1);
		dayUnviewed[d] = sd.colLong(2);
	}
	sd.finalize();

	auto sc = db.prepare(
		"SELECT substr(e.created_at, 1, 10) AS d, COUNT(DISTINCT c.sha || ':' || c.repo) "
		~ "FROM entry_commits c JOIN entries e ON e.entry_hash = c.entry_hash WHERE " ~ filt ~ " GROUP BY d;"
	);
	while (sc.stepRow())
		dayCommits[sc.colText(0)] = sc.colLong(1);
	sc.finalize();

	JSONValue dailySeries = JSONValue.emptyArray;
	auto now = Clock.currTime.toUTC();
	foreach (offset; 0 .. days)
	{
		auto d = epochDateUtc(now - dur!"days"(days - 1 - offset));
		JSONValue p;
		p["date"] = d;
		p["entries"] = (d in dayEntries) ? dayEntries[d] : 0;
		p["unviewed"] = (d in dayUnviewed) ? dayUnviewed[d] : 0;
		p["commits"] = (d in dayCommits) ? dayCommits[d] : 0;
		dailySeries.array ~= p;
	}

	// Breakdown by scope (level 1 of primary_topic)
	JSONValue byScope = JSONValue.emptyArray;
	auto bs = db.prepare(
		"SELECT CASE WHEN instr(e.primary_topic, '/') > 0 THEN substr(e.primary_topic, 1, instr(e.primary_topic, '/') - 1) ELSE e.primary_topic END AS sc, "
		~ "COUNT(DISTINCT e.entry_hash) AS total, "
		~ "COUNT(DISTINCT CASE WHEN v.entry_hash IS NULL THEN e.entry_hash END) AS unv "
		~ "FROM entries e LEFT JOIN entry_views v ON v.entry_hash = e.entry_hash "
		~ "WHERE " ~ filt ~ " GROUP BY sc ORDER BY total DESC LIMIT 12;"
	);
	while (bs.stepRow())
	{
		JSONValue item;
		item["label"] = bs.colText(0);
		item["key"] = bs.colText(0);
		item["value"] = bs.colLong(1);
		item["unviewed"] = bs.colLong(2);
		byScope.array ~= item;
	}
	bs.finalize();

	// Breakdown by harness
	JSONValue byHarness = JSONValue.emptyArray;
	auto bh = db.prepare(
		"SELECT CASE WHEN e.harness = '' THEN 'unknown' ELSE e.harness END AS h, "
		~ "COUNT(DISTINCT e.entry_hash) AS total, "
		~ "COUNT(DISTINCT CASE WHEN v.entry_hash IS NULL THEN e.entry_hash END) AS unv "
		~ "FROM entries e LEFT JOIN entry_views v ON v.entry_hash = e.entry_hash "
		~ "WHERE " ~ filt ~ " GROUP BY h ORDER BY total DESC LIMIT 12;"
	);
	while (bh.stepRow())
	{
		JSONValue item;
		item["label"] = bh.colText(0);
		item["key"] = bh.colText(0);
		item["value"] = bh.colLong(1);
		item["unviewed"] = bh.colLong(2);
		byHarness.array ~= item;
	}
	bh.finalize();

	long dedupSaved = max(0L, totalMemberships - totalEntries);

	JSONValue out_;
	out_["totalEntries"] = totalEntries;
	out_["unviewedEntries"] = unviewedEntries;
	out_["totalMemberships"] = totalMemberships;
	out_["dedupSaved"] = dedupSaved;
	out_["totalCommits"] = totalCommits;
	out_["unviewedCommits"] = unviewedCommits;
	out_["activeTopics"] = activeTopics;
	out_["concretedTopics"] = concretedTopics;
	out_["dailySeries"] = dailySeries;
	out_["byScope"] = byScope;
	out_["byHarness"] = byHarness;
	return out_;
}

unittest
{
	assert(isSlugChar('a') && isSlugChar('9') && isSlugChar('-') && !isSlugChar('/'));
	assert(isValidStoreLevel("personal") && isValidStoreLevel("org") && !isValidStoreLevel("invalid"));
	assert(isValidStoreBackend("folder") && isValidStoreBackend("gdrive") && isValidStoreBackend("http"));
	assert(isValidLens("topic") && isValidLens("harness") && isValidLens("machine"));

	assert(normalizeTopicPath(`DevCentr\_workspace\Junctions & Worktrees`) == "devcentr/_workspace/junctions-worktrees");
	assert(normalizeTopicPath("dlang-supplemental") == "dlang-supplemental/_workspace");

	auto db = new SqliteDb(":memory:");
	initSchema(db);
	auto now = isoNow();
	ensureTopicChain(db, "dev-centr/rundock/ui", now);
	concreteTopic(db, "dev-centr/rundock/ui", true, "dev-centr/rundock/desktop-ui");
	assert(resolveTopicAlias(db, "dev-centr/rundock/desktop-ui") == "dev-centr/rundock/ui");
}
