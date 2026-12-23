import assert from "node:assert/strict";
import test from "node:test";

import {
  applyA2UIMessage,
  collectReachableIds,
  extractVegaBarPoints,
  getByPointer,
  processA2UIMessages,
  resolveContext,
  resolveDynamic,
  setByPointer,
} from "../src/processor.ts";

test("RFC-6901 JSON Pointer get/set/remove", () => {
  const model = { stats: { unviewed: 4 }, "a/b": { "c~d": "ok" }, list: ["x", "y"] };
  assert.equal(getByPointer(model, "/stats/unviewed"), 4);
  assert.equal(getByPointer(model, "/a~1b/c~0d"), "ok");
  assert.equal(getByPointer(model, "/list/1"), "y");
  assert.equal(getByPointer(model, "/missing/path"), undefined);

  const updated = setByPointer(model, "/stats/unviewed", 9, "replace");
  assert.equal(getByPointer(updated, "/stats/unviewed"), 9);
  assert.equal(getByPointer(model, "/stats/unviewed"), 4);

  const removed = setByPointer(updated, "/stats/unviewed", undefined, "remove");
  assert.equal(getByPointer(removed, "/stats/unviewed"), undefined);
});

test("processA2UIMessages handles create, updateComponents, updateDataModel, delete", () => {
  const msgs = [
    {
      version: "1.0",
      createSurface: {
        surfaceId: "home",
        catalogId: "https://devcentr.org/a2ui/catalogs/agent-changelog/v1/catalog.json",
        components: [
          { id: "root", component: "Column", children: ["kpi"] },
          { id: "kpi", component: "MetricCard", label: "Unviewed", value: { path: "/metrics/unviewed" } },
        ],
        dataModel: { metrics: { unviewed: 7 } },
      },
    },
    {
      version: "1.0",
      updateDataModel: {
        surfaceId: "home",
        path: "/metrics/unviewed",
        op: "replace",
        value: 12,
      },
    },
    {
      version: "1.0",
      updateComponents: {
        surfaceId: "home",
        components: [
          { id: "kpi2", component: "MetricCard", label: "Commits", value: 3 },
          { id: "root", component: "Column", children: ["kpi", "kpi2"] },
        ],
      },
    },
  ];

  const surfaces = processA2UIMessages(msgs);
  assert.ok(surfaces.home);
  assert.equal(resolveDynamic(surfaces.home.components.kpi.value, surfaces.home.dataModel), 12);
  assert.deepEqual(surfaces.home.components.root.children, ["kpi", "kpi2"]);

  const ctx = resolveContext({ count: { path: "/metrics/unviewed" }, fixed: "abc" }, surfaces.home.dataModel);
  assert.deepEqual(ctx, { count: 12, fixed: "abc" });

  const afterDelete = applyA2UIMessage(surfaces, { version: "1.0", deleteSurface: { surfaceId: "home" } });
  assert.equal(afterDelete.home, undefined);
});

test("collectReachableIds detects cycles without infinite recursion", () => {
  const comps = {
    root: { id: "root", component: "Column", children: ["a"] },
    a: { id: "a", component: "Card", child: "b" },
    b: { id: "b", component: "Card", child: "a" },
  };
  const res = collectReachableIds(comps, "root");
  assert.deepEqual(res.order, ["root", "a", "b"]);
  assert.deepEqual(res.cycles, ["a"]);
});

test("extractVegaBarPoints parses inline Vega-Lite spec", () => {
  const pts = extractVegaBarPoints({
    data: { values: [{ day: "Mon", count: 5 }, { day: "Tue", count: 8 }] },
    encoding: { x: { field: "day" }, y: { field: "count" } },
  });
  assert.equal(pts.length, 2);
  assert.equal(pts[0].label, "Mon");
  assert.equal(pts[1].value, 8);
});
