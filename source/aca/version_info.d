module aca.version_info;

import std.string : strip;

enum string APP_VERSION = strip(import("VERSION"));
enum ushort DEFAULT_HTTP_PORT = 17395;
enum string PIPE_NAME = `\\.\pipe\devcentr-agent-chat-aggregator-v1`;
enum string A2UI_CHANGELOG_CATALOG_ID = "https://devcentr.org/a2ui/catalogs/agent-changelog/v1/catalog.json";
