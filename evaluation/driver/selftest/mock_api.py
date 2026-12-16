#!/usr/bin/env python3
"""A scripted stand-in for the model API, for the self-test of the driver. It makes no model call.

The real `claude` command is pointed at this server (ANTHROPIC_BASE_URL); the server answers every request of the
session with the next step of a script, so the real command runs its real tools under the flags of the adapter. This
proves the permission flags, the turn limit and the stream-json output of the installed version without a model.

usage: mock_api.py <port> <script.json> [<log.jsonl>]

The script is a JSON list of steps. A step is a list of content blocks the "model" returns:
  {"type": "text", "text": "..."}                                    a final or intermediate text
  {"type": "tool_use", "name": "Bash", "input": {"command": "..."}}  a tool call (the command executes it)
The step used for a request is the number of tool results already present in the conversation, so each tool call
advances the script by one step. When the script is exhausted the server answers with a short text.
Requests that do not belong to the main conversation (no Bash tool offered) get a short text answer.
Every request is appended to the log with its tool names and the number of tool results.
Every answer reports 1000 input tokens and 50 output tokens (in the streamed form 1000 at the start and 50 at the end), and the
count_tokens endpoint answers 100, so that the self-test can check the token sums of a session.
"""
import json
import sys
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer
from socketserver import ThreadingMixIn

PORT = int(sys.argv[1])
SCRIPT = json.load(open(sys.argv[2]))
LOG = sys.argv[3] if len(sys.argv) > 3 else None
LOCK = threading.Lock()


def count_tool_results(messages):
    n = 0
    for m in messages:
        c = m.get("content")
        if isinstance(c, list):
            for b in c:
                if isinstance(b, dict) and b.get("type") == "tool_result":
                    n += 1
    return n


def sse(event, data):
    return ("event: %s\ndata: %s\n\n" % (event, json.dumps(data))).encode("utf-8")


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def _json(self, code, obj):
        body = json.dumps(obj).encode("utf-8")
        self.send_response(code)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self._json(404, {"type": "error", "error": {"type": "not_found_error", "message": "mock"}})

    def do_POST(self):
        length = int(self.headers.get("content-length", 0))
        raw = self.rfile.read(length) if length else b"{}"
        try:
            req = json.loads(raw.decode("utf-8"))
        except Exception:
            req = {}
        path = self.path.split("?")[0]
        if path.endswith("/count_tokens"):
            self._json(200, {"input_tokens": 100})
            return
        tools = [t.get("name") for t in req.get("tools", []) if isinstance(t, dict)]
        main = "Bash" in tools
        n = count_tool_results(req.get("messages", []))
        if main and n < len(SCRIPT):
            blocks = SCRIPT[n]
        else:
            blocks = [{"type": "text", "text": "ok"}]
        with LOCK:
            if LOG:
                with open(LOG, "a") as f:
                    f.write(json.dumps({"path": self.path, "model": req.get("model"), "main": main, "tool_results": n,
                                        "tools": tools, "stream": req.get("stream")}) + "\n")
        has_tool = any(b.get("type") == "tool_use" for b in blocks)
        if not req.get("stream"):
            content = []
            for i, b in enumerate(blocks):
                if b["type"] == "tool_use":
                    content.append({"type": "tool_use", "id": "toolu_mock%d_%d" % (n, i), "name": b["name"], "input": b["input"]})
                else:
                    content.append({"type": "text", "text": b["text"]})
            self._json(200, {"id": "msg_mock%d" % n, "type": "message", "role": "assistant", "model": req.get("model", "mock"),
                             "content": content, "stop_reason": "tool_use" if has_tool else "end_turn", "stop_sequence": None,
                             "usage": {"input_tokens": 1000, "output_tokens": 50, "cache_read_input_tokens": 0, "cache_creation_input_tokens": 0}})
            return
        out = [sse("message_start", {"type": "message_start", "message": {
            "id": "msg_mock%d" % n, "type": "message", "role": "assistant", "model": req.get("model", "mock"), "content": [],
            "stop_reason": None, "stop_sequence": None,
            "usage": {"input_tokens": 1000, "output_tokens": 1, "cache_read_input_tokens": 0, "cache_creation_input_tokens": 0}}})]
        for i, b in enumerate(blocks):
            if b["type"] == "tool_use":
                out.append(sse("content_block_start", {"type": "content_block_start", "index": i, "content_block": {
                    "type": "tool_use", "id": "toolu_mock%d_%d" % (n, i), "name": b["name"], "input": {}}}))
                out.append(sse("content_block_delta", {"type": "content_block_delta", "index": i, "delta": {
                    "type": "input_json_delta", "partial_json": json.dumps(b["input"])}}))
            else:
                out.append(sse("content_block_start", {"type": "content_block_start", "index": i, "content_block": {"type": "text", "text": ""}}))
                out.append(sse("content_block_delta", {"type": "content_block_delta", "index": i, "delta": {"type": "text_delta", "text": b["text"]}}))
            out.append(sse("content_block_stop", {"type": "content_block_stop", "index": i}))
        out.append(sse("message_delta", {"type": "message_delta", "delta": {"stop_reason": "tool_use" if has_tool else "end_turn", "stop_sequence": None},
                                         "usage": {"output_tokens": 50}}))
        out.append(sse("message_stop", {"type": "message_stop"}))
        body = b"".join(out)
        self.send_response(200)
        self.send_header("content-type", "text/event-stream")
        self.send_header("cache-control", "no-cache")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


class Server(ThreadingMixIn, HTTPServer):
    daemon_threads = True


if __name__ == "__main__":
    Server(("127.0.0.1", PORT), Handler).serve_forever()
