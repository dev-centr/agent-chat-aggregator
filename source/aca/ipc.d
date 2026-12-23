/// Minimal Named Pipe (`\\.\pipe\devcentr-agent-chat-aggregator-v1`) / Unix socket
/// IPC server and health/shutdown helpers for local FreeCLI engine lifecycle (SM-n).
module aca.ipc;

import core.thread : Thread;
import core.time : msecs;
import std.conv : to;
import std.file : exists, remove;
import std.json;
import std.path : buildPath;
import std.process : Config, execute;
import std.string : strip;

import aca.httpd;
import aca.schema;
import aca.version_info;

string unixSocketPath() @trusted
{
	return buildPath(ensureDataDir(), "agent-chat-aggregator.sock");
}

void startPipeListener(EngineState state) @trusted
{
	version (Windows)
	{
		import core.sys.windows.windows;
		import std.utf : toUTF16z;

		enum DWORD ACA_PIPE_REJECT_REMOTE_CLIENTS = 0x00000008;

		auto t = new Thread(() {
			auto wname = PIPE_NAME.toUTF16z;
			while (!state.stopFlag)
			{
				HANDLE hPipe = CreateNamedPipeW(
					wname,
					PIPE_ACCESS_DUPLEX,
					PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT | ACA_PIPE_REJECT_REMOTE_CLIENTS,
					4,
					65536,
					65536,
					500,
					null,
				);
				if (hPipe == INVALID_HANDLE_VALUE)
				{
					Thread.sleep(msecs(250));
					continue;
				}
				BOOL connected = ConnectNamedPipe(hPipe, null)
					? TRUE
					: (GetLastError() == ERROR_PIPE_CONNECTED);
				if (connected)
				{
					char[4096] buf;
					DWORD readBytes = 0;
					if (ReadFile(hPipe, buf.ptr, cast(DWORD) buf.length, &readBytes, null) && readBytes > 0)
					{
						auto line = buf[0 .. readBytes].idup.strip();
						JSONValue resp;
						resp["ok"] = true;
						resp["version"] = APP_VERSION;
						resp["pipe"] = PIPE_NAME;
						try
						{
							auto req = parseJSON(line);
							auto m = ("method" in req && req["method"].type == JSONType.string) ? req["method"].str : "ping";
							if (m == "shutdown")
							{
								state.stopFlag = true;
								resp["stopping"] = true;
							}
							else if (m == "status")
							{
								synchronized (state.mutex)
									resp["analytics"] = computeAnalytics(state.db, [], 14);
							}
							else
							{
								resp["pong"] = true;
							}
						}
						catch (Exception e)
						{
							resp["ok"] = false;
							resp["error"] = e.msg;
						}
						auto outLine = resp.toString() ~ "\n";
						DWORD written = 0;
						WriteFile(hPipe, outLine.ptr, cast(DWORD) outLine.length, &written, null);
						FlushFileBuffers(hPipe);
					}
					DisconnectNamedPipe(hPipe);
				}
				CloseHandle(hPipe);
			}
		});
		t.isDaemon = true;
		t.start();
	}
}

bool engineHealthCheck(ushort port, out JSONValue info) @trusted
{
	auto url = "http://127.0.0.1:" ~ port.to!string ~ "/v1/health";
	auto res = execute(["curl", "-sS", "--max-time", "2", url], null, Config.suppressConsole);
	if (res.status != 0)
		return false;
	try
	{
		info = parseJSON(res.output);
		return ("ok" in info && info["ok"].type == JSONType.true_);
	}
	catch (Exception)
	{
		return false;
	}
}

bool engineRequestShutdown(ushort port) @trusted
{
	auto url = "http://127.0.0.1:" ~ port.to!string ~ "/v1/engine/shutdown";
	auto res = execute(
		["curl", "-sS", "--max-time", "2", "-X", "POST", url],
		null,
		Config.suppressConsole,
	);
	return res.status == 0;
}
