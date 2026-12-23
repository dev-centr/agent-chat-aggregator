/// Generates valid A2UI v1.0 surface message arrays using the
/// `https://devcentr.org/a2ui/catalogs/agent-changelog/v1/catalog.json` catalog.
module aca.a2ui_gen;

import std.conv : to;
import std.json;

import aca.schema;
import aca.sqlite_dyn;
import aca.stores;
import aca.version_info;

private JSONValue timelineComponent(const ref EntryRecord r, string id, bool expanded = false) @trusted
{
	JSONValue c;
	c["id"] = id;
	c["component"] = "TimelineEntry";
	c["entryHash"] = r.entryHash;
	c["title"] = r.title;
	c["summary"] = r.summary;
	c["bodyMarkdown"] = r.bodyMd;
	c["primaryTopic"] = r.primaryTopic;
	c["harness"] = r.harness;
	c["model"] = r.model;
	c["machine"] = r.machine;
	c["createdAt"] = r.createdAt;
	c["viewed"] = r.viewed;
	c["expanded"] = expanded;

	JSONValue alt = JSONValue.emptyArray;
	foreach (a; r.alsoIn) alt.array ~= JSONValue(a);
	c["alsoIn"] = alt;

	JSONValue sb = JSONValue.emptyArray;
	foreach (s; r.storeIds) sb.array ~= JSONValue(s);
	c["storeBadges"] = sb;

	JSONValue commits = JSONValue.emptyArray;
	foreach (cm; r.commits)
	{
		JSONValue jc;
		jc["sha"] = cm.sha;
		jc["repo"] = cm.repo;
		jc["message"] = cm.message;
		jc["url"] = cm.url;
		commits.array ~= jc;
	}
	c["commits"] = commits;

	JSONValue diff;
	diff["filesChanged"] = r.filesChanged;
	diff["additions"] = r.additions;
	diff["deletions"] = r.deletions;
	c["diffStats"] = diff;

	if (r.a2uiJson.length)
	{
		try
			c["nestedSurface"] = parseJSON(r.a2uiJson);
		catch (Exception)
		{
		}
	}
	return c;
}

JSONValue buildHomeSurface(SqliteDb db, const(string)[] storeIds, int days = 14) @trusted
{
	auto stats = computeAnalytics(db, storeIds, days);
	auto recent = queryEntries(db, storeIds, "", "topic", "", false, 20);
	auto unviewed = stats["unviewedEntries"].integer;
	auto totalEntries = stats["totalEntries"].integer;
	auto dedupSaved = stats["dedupSaved"].integer;
	auto unviewedCommits = stats["unviewedCommits"].integer;
	auto totalCommits = stats["totalCommits"].integer;
	auto concretedTopics = stats["concretedTopics"].integer;
	auto activeTopics = stats["activeTopics"].integer;

	JSONValue components = JSONValue.emptyArray;

	// KPI row
	JSONValue kpiRow;
	kpiRow["id"] = "kpi-row";
	kpiRow["component"] = "Row";
	kpiRow["gap"] = 12;
	kpiRow["children"] = JSONValue([
		JSONValue("kpi-unviewed"),
		JSONValue("kpi-commits"),
		JSONValue("kpi-topics"),
		JSONValue("kpi-stores"),
	]);
	components.array ~= kpiRow;

	JSONValue k1;
	k1["id"] = "kpi-unviewed";
	k1["component"] = "MetricCard";
	k1["label"] = "Unviewed Updates";
	k1["value"] = JSONValue(["path": JSONValue("/metrics/unviewedEntries")]);
	k1["subtitle"] = totalEntries.to!string ~ " deduplicated total";
	k1["accent"] = unviewed > 0 ? "positive" : "default";
	k1["action"] = JSONValue(["name": JSONValue("filter_unviewed")]);
	components.array ~= k1;

	JSONValue k2;
	k2["id"] = "kpi-commits";
	k2["component"] = "MetricCard";
	k2["label"] = "Unviewed Commits";
	k2["value"] = JSONValue(["path": JSONValue("/metrics/unviewedCommits")]);
	k2["subtitle"] = totalCommits.to!string ~ " commits tracked";
	k2["accent"] = unviewedCommits > 0 ? "positive" : "default";
	components.array ~= k2;

	JSONValue k3;
	k3["id"] = "kpi-topics";
	k3["component"] = "MetricCard";
	k3["label"] = "Topics Concreted";
	k3["value"] = concretedTopics.to!string ~ " / " ~ activeTopics.to!string;
	k3["subtitle"] = "Promotes at 3+ entries";
	components.array ~= k3;

	JSONValue k4;
	k4["id"] = "kpi-stores";
	k4["component"] = "MetricCard";
	k4["label"] = "Subscribed Stores";
	k4["value"] = storeIds.length;
	k4["subtitle"] = dedupSaved.to!string ~ " duplicates merged";
	k4["action"] = JSONValue(["name": JSONValue("open_stores")]);
	components.array ~= k4;

	// Activity chart
	JSONValue chart;
	chart["id"] = "activity-chart";
	chart["component"] = "ActivityBarChart";
	chart["title"] = "Daily entries & commits (last " ~ days.to!string ~ " days)";
	chart["series"] = JSONValue(["path": JSONValue("/dailySeries")]);
	chart["height"] = 180;
	components.array ~= chart;

	// Breakdown charts row
	JSONValue bdRow;
	bdRow["id"] = "breakdown-row";
	bdRow["component"] = "Row";
	bdRow["gap"] = 12;
	bdRow["children"] = JSONValue([JSONValue("bd-scope"), JSONValue("bd-harness")]);
	components.array ~= bdRow;

	JSONValue bdScope;
	bdScope["id"] = "bd-scope";
	bdScope["component"] = "BreakdownChart";
	bdScope["title"] = "By Scope / Org";
	bdScope["items"] = JSONValue(["path": JSONValue("/byScope")]);
	bdScope["action"] = JSONValue(["name": JSONValue("open_scope")]);
	components.array ~= bdScope;

	JSONValue bdHarness;
	bdHarness["id"] = "bd-harness";
	bdHarness["component"] = "BreakdownChart";
	bdHarness["title"] = "By Harness";
	bdHarness["items"] = JSONValue(["path": JSONValue("/byHarness")]);
	bdHarness["action"] = JSONValue(["name": JSONValue("open_harness")]);
	components.array ~= bdHarness;

	// Recent timeline entries
	JSONValue entryIds = JSONValue.emptyArray;
	foreach (i, ref e; recent)
	{
		auto cid = "entry-" ~ i.to!string;
		entryIds.array ~= JSONValue(cid);
		components.array ~= timelineComponent(e, cid, false);
	}

	JSONValue feedHeading;
	feedHeading["id"] = "feed-heading";
	feedHeading["component"] = "Text";
	feedHeading["variant"] = "h3";
	feedHeading["text"] = "Latest updates across subscribed stores";
	components.array ~= feedHeading;

	if (recent.length == 0)
	{
		JSONValue emptyBanner;
		emptyBanner["id"] = "empty-feed";
		emptyBanner["component"] = "StatusBanner";
		emptyBanner["tone"] = "info";
		emptyBanner["title"] = "No changelog entries yet";
		emptyBanner["message"] = "File an update from an agent CLI, ingest from Chat Atlas, or sync a shared folder/cloud store.";
		emptyBanner["action"] = JSONValue(["name": JSONValue("ingest_chat_atlas"), "label": JSONValue("Ingest Chat Atlas")]);
		components.array ~= emptyBanner;
		entryIds.array ~= JSONValue("empty-feed");
	}

	JSONValue feedList;
	feedList["id"] = "feed-list";
	feedList["component"] = "List";
	feedList["children"] = entryIds;
	components.array ~= feedList;

	JSONValue root;
	root["id"] = "root";
	root["component"] = "Column";
	root["gap"] = 16;
	root["children"] = JSONValue([
		JSONValue("kpi-row"),
		JSONValue("activity-chart"),
		JSONValue("breakdown-row"),
		JSONValue("feed-heading"),
		JSONValue("feed-list"),
	]);
	components.array ~= root;

	JSONValue dataModel;
	dataModel["metrics"] = JSONValue([
		"unviewedEntries": JSONValue(unviewed),
		"unviewedCommits": JSONValue(unviewedCommits),
		"totalEntries": JSONValue(totalEntries),
		"dedupSaved": JSONValue(dedupSaved),
	]);
	dataModel["dailySeries"] = stats["dailySeries"];
	dataModel["byScope"] = stats["byScope"];
	dataModel["byHarness"] = stats["byHarness"];

	JSONValue msg;
	msg["version"] = "1.0";
	JSONValue cs;
	cs["surfaceId"] = "home";
	cs["catalogId"] = A2UI_CHANGELOG_CATALOG_ID;
	cs["components"] = components;
	cs["dataModel"] = dataModel;
	msg["createSurface"] = cs;

	JSONValue wrap;
	wrap["surfaceId"] = "home";
	wrap["catalogId"] = A2UI_CHANGELOG_CATALOG_ID;
	wrap["messages"] = JSONValue([msg]);
	return wrap;
}

JSONValue buildTopicSurface(
	SqliteDb db,
	string topicPath,
	string lens,
	const(string)[] storeIds,
	string search = "",
	bool unviewedOnly = false,
) @trusted
{
	auto entries = queryEntries(db, storeIds, topicPath, lens, search, unviewedOnly, 100);
	long unviewedCount = 0;
	long commitTotal = 0;
	foreach (ref e; entries)
	{
		if (!e.viewed) unviewedCount++;
		commitTotal += cast(long) e.commits.length;
	}

	string topicStatus = "";
	if (lens == "topic" && topicPath.length)
	{
		auto norm = normalizeTopicPath(topicPath);
		auto st = db.prepare("SELECT status FROM topics WHERE path = ?1 LIMIT 1;");
		st.bind(1, norm);
		if (st.stepRow()) topicStatus = st.colText(0);
		st.finalize();
	}

	JSONValue components = JSONValue.emptyArray;
	JSONValue rootKids = JSONValue.emptyArray;

	if (topicPath.length)
	{
		JSONValue crumb;
		crumb["id"] = "crumb";
		crumb["component"] = "TopicBreadcrumb";
		crumb["path"] = topicPath;
		crumb["lens"] = lens;
		if (topicStatus.length) crumb["status"] = topicStatus;
		crumb["action"] = JSONValue(["name": JSONValue("open_topic")]);
		components.array ~= crumb;
		rootKids.array ~= JSONValue("crumb");
	}

	JSONValue kpiRow;
	kpiRow["id"] = "topic-kpis";
	kpiRow["component"] = "Row";
	kpiRow["gap"] = 12;
	kpiRow["children"] = JSONValue([JSONValue("t-entries"), JSONValue("t-unviewed"), JSONValue("t-commits")]);
	components.array ~= kpiRow;
	rootKids.array ~= JSONValue("topic-kpis");

	components.array ~= JSONValue([
		"id": JSONValue("t-entries"),
		"component": JSONValue("MetricCard"),
		"label": JSONValue("Entries"),
		"value": JSONValue(entries.length),
	]);
	components.array ~= JSONValue([
		"id": JSONValue("t-unviewed"),
		"component": JSONValue("MetricCard"),
		"label": JSONValue("Unviewed"),
		"value": JSONValue(unviewedCount),
		"accent": JSONValue(unviewedCount > 0 ? "positive" : "default"),
	]);
	components.array ~= JSONValue([
		"id": JSONValue("t-commits"),
		"component": JSONValue("MetricCard"),
		"label": JSONValue("Commits"),
		"value": JSONValue(commitTotal),
	]);

	JSONValue listKids = JSONValue.emptyArray;
	if (entries.length == 0)
	{
		JSONValue empty;
		empty["id"] = "topic-empty";
		empty["component"] = "StatusBanner";
		empty["tone"] = "neutral";
		empty["title"] = "No matching updates";
		empty["message"] = "Adjust your search filter, lens, or subscribed stores to see more entries.";
		components.array ~= empty;
		listKids.array ~= JSONValue("topic-empty");
	}
	else
	{
		foreach (i, ref e; entries)
		{
			auto id = "te-" ~ i.to!string;
			listKids.array ~= JSONValue(id);
			components.array ~= timelineComponent(e, id, false);
		}
	}

	JSONValue list;
	list["id"] = "topic-list";
	list["component"] = "List";
	list["children"] = listKids;
	components.array ~= list;
	rootKids.array ~= JSONValue("topic-list");

	JSONValue root;
	root["id"] = "root";
	root["component"] = "Column";
	root["gap"] = 14;
	root["children"] = rootKids;
	components.array ~= root;

	auto sid = topicPath.length ? "topic:" ~ topicPath : "topic:all";
	JSONValue msg;
	msg["version"] = "1.0";
	msg["createSurface"] = JSONValue([
		"surfaceId": JSONValue(sid),
		"catalogId": JSONValue(A2UI_CHANGELOG_CATALOG_ID),
		"components": components,
		"dataModel": JSONValue.emptyObject,
	]);

	JSONValue wrap;
	wrap["surfaceId"] = sid;
	wrap["catalogId"] = A2UI_CHANGELOG_CATALOG_ID;
	wrap["messages"] = JSONValue([msg]);
	return wrap;
}

JSONValue buildEntrySurface(SqliteDb db, string entryHash) @trusted
{
	EntryRecord r;
	if (!getEntryByHash(db, entryHash, r))
	{
		JSONValue empty;
		empty["error"] = "Entry not found";
		return empty;
	}

	JSONValue components = JSONValue.emptyArray;
	JSONValue crumb;
	crumb["id"] = "crumb";
	crumb["component"] = "TopicBreadcrumb";
	crumb["path"] = r.primaryTopic;
	crumb["lens"] = "topic";
	crumb["action"] = JSONValue(["name": JSONValue("open_topic")]);
	components.array ~= crumb;

	components.array ~= timelineComponent(r, "entry-detail", true);

	JSONValue badges = JSONValue.emptyArray;
	if (r.harness.length) badges.array ~= JSONValue(["label": JSONValue("harness:" ~ r.harness)]);
	if (r.model.length) badges.array ~= JSONValue(["label": JSONValue("model:" ~ r.model)]);
	if (r.machine.length) badges.array ~= JSONValue(["label": JSONValue("machine:" ~ r.machine)]);
	badges.array ~= JSONValue(["label": JSONValue("hash:" ~ (r.entryHash.length > 12 ? r.entryHash[0 .. 12] : r.entryHash))]);

	JSONValue badgeStrip;
	badgeStrip["id"] = "meta-badges";
	badgeStrip["component"] = "BadgeStrip";
	badgeStrip["items"] = badges;
	components.array ~= badgeStrip;

	JSONValue root;
	root["id"] = "root";
	root["component"] = "Column";
	root["gap"] = 14;
	root["children"] = JSONValue([JSONValue("crumb"), JSONValue("meta-badges"), JSONValue("entry-detail")]);
	components.array ~= root;

	auto sid = "entry:" ~ r.entryHash;
	JSONValue msg;
	msg["version"] = "1.0";
	msg["createSurface"] = JSONValue([
		"surfaceId": JSONValue(sid),
		"catalogId": JSONValue(A2UI_CHANGELOG_CATALOG_ID),
		"components": components,
		"dataModel": JSONValue.emptyObject,
	]);

	JSONValue wrap;
	wrap["surfaceId"] = sid;
	wrap["catalogId"] = A2UI_CHANGELOG_CATALOG_ID;
	wrap["messages"] = JSONValue([msg]);
	wrap["entry"] = entryToJson(r);
	return wrap;
}
