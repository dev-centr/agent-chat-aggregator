module app;

import tgc.gcobj;
import dui.cli_launch : CliLaunchSpec;
import dui.window.cli_launch_window : runCliWithLaunchWindow, runServiceWithLaunchWindow;

import std.stdio : stderr;

import prohelp.config : InterceptConfig;
import prohelp.intercept : interceptHelp;

import aca.cli : runCli, UsageException;
import aca.version_info : APP_VERSION;

private immutable string embeddedHelpKdl = import("help.kdl");

int main(string[] args)
{
	CliLaunchSpec spec;
	spec.toolName = "Agent Chat Aggregator";
	bool serving = args.length >= 2 && args[1] == "serve";
	if (serving)
		return runServiceWithLaunchWindow(spec, () => runAggregatorCli(args));
	return runCliWithLaunchWindow(spec, () => runAggregatorCli(args));
}

int runAggregatorCli(string[] args)
{
	// Skip help intercept on bare `--version` / `-V` so CI and callers get clean SemVer output.
	if (args.length >= 2 && (args[1] == "--version" || args[1] == "-V"))
		return runCli(args);

	auto helpCfg = InterceptConfig.fromContent(embeddedHelpKdl, "help.kdl").withVersion(APP_VERSION);
	auto helpResult = interceptHelp(args, helpCfg);
	if (helpResult.consumed)
		return helpResult.exitCode;

	try
	{
		return runCli(args);
	}
	catch (UsageException e)
	{
		stderr.writeln("agent-chat-aggregator: ", e.msg);
		return 2;
	}
	catch (Exception e)
	{
		stderr.writeln("agent-chat-aggregator: ", e.msg);
		return 1;
	}
}

unittest
{
	import aca.ingest;
	import aca.schema;
	import aca.sqlite_dyn;
	import aca.stores;
	import aca.a2ui_gen;
	import std.file : exists, mkdirRecurse, rmdirRecurse;
	import std.path : buildPath;
	import std.file : tempDir;
	import std.uuid : randomUUID;

	auto db = new SqliteDb(":memory:");
	initSchema(db);

	// 1. Cross-store deduplication & shared view state
	FileEntryInput e1;
	e1.title = "Remove stray dlang-supplemental junction";
	e1.summary = "Removed junction safely and rewired worktrees.";
	e1.bodyMd = "- Verified absent\n- Verified dui intact";
	e1.primaryTopic = "dev-centr/_workspace/junctions-and-worktrees";
	e1.alsoIn = ["dlang-supplemental/dui", "dev-centr/ibex-install-builder", "dev-centr/rundock"];
	e1.storeId = "personal";
	e1.harness = "antigravity";
	e1.machine = "desktop-1";
	e1.sourceSession = "db9c973d-6438-4a0c-bd1b-7d6dec93b36c";
	e1.createdAt = "2026-12-18T13:06:15Z";
	e1.filesChanged = 4;
	e1.additions = 12;
	e1.deletions = 8;

	auto r1 = fileEntry(db, e1);
	assert(!r1.existed);

	// Re-file identical entry into org store -> must deduplicate!
	e1.storeId = "dev-centr-org";
	auto r2 = fileEntry(db, e1);
	assert(r2.existed);
	assert(r1.entryHash == r2.entryHash);

	auto analytics = computeAnalytics(db, ["personal", "dev-centr-org"], 14);
	assert(analytics["totalEntries"].integer == 1);
	assert(analytics["totalMemberships"].integer == 2);
	assert(analytics["dedupSaved"].integer == 1);
	assert(analytics["unviewedEntries"].integer == 1);

	// Marking viewed in one lens marks viewed across BOTH stores!
	markEntryViewed(db, r1.entryHash, true);
	auto afterView = computeAnalytics(db, ["personal", "dev-centr-org"], 14);
	assert(afterView["unviewedEntries"].integer == 0);

	// 2. Multi-lens trees (topic / harness / machine)
	auto topicTree = buildHierarchyTree(db, "topic", ["personal", "dev-centr-org"]);
	assert(topicTree.length >= 2); // dev-centr and dlang-supplemental (via also_in)
	auto harnessTree = buildHierarchyTree(db, "harness", ["personal", "dev-centr-org"]);
	assert(harnessTree.length == 1 && harnessTree[0].label == "antigravity");
	auto machineTree = buildHierarchyTree(db, "machine", ["personal", "dev-centr-org"]);
	assert(machineTree.length == 1 && machineTree[0].label == "desktop-1");

	// 3. Progressive concretization at >= 3 entries
	foreach (i; 0 .. 2)
	{
		FileEntryInput ex;
		ex.title = "Extra cleanup " ~ (i == 0 ? "A" : "B");
		ex.primaryTopic = "dev-centr/_workspace/junctions-and-worktrees";
		ex.storeId = "personal";
		fileEntry(db, ex);
	}
	auto topics = listTopics(db, ["personal"]);
	bool foundConcreted = false;
	foreach (t; topics)
		if (t.path == "dev-centr/_workspace/junctions-and-worktrees" && t.status == "concreted")
			foundConcreted = true;
	assert(foundConcreted);

	// 4. A2UI v1.0 home surface payload validity
	auto home = buildHomeSurface(db, ["personal", "dev-centr-org"], 14);
	assert(home["surfaceId"].str == "home");
	assert(home["messages"].array.length == 1);
	assert(home["messages"].array[0]["version"].str == "1.0");
	assert(home["messages"].array[0]["createSurface"]["components"].array.length >= 8);
}
