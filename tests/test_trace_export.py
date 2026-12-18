import base64
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer

from assistant.config import Settings
from assistant.services.trace_export import tracer_provider_reporting_to_langfuse


def received_by_a_stand_in_langfuse(public_key: str, secret_key: str) -> list[tuple[str, str | None]]:
    """Record one span and return (path, Authorization header) of every request a local server got."""
    requests_received = []

    class StandInLangfuse(BaseHTTPRequestHandler):
        def do_POST(self):
            self.rfile.read(int(self.headers["Content-Length"]))
            requests_received.append((self.path, self.headers.get("Authorization")))
            self.send_response(200)
            self.end_headers()

        def log_message(self, *args):
            pass

    server = HTTPServer(("127.0.0.1", 0), StandInLangfuse)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        settings = Settings(
            _env_file=None,
            langfuse_host=f"http://127.0.0.1:{server.server_port}",
            langfuse_public_key=public_key,
            langfuse_secret_key=secret_key,
        )
        provider = tracer_provider_reporting_to_langfuse(settings)
        provider.get_tracer("test").start_span("turn").end()
        provider.shutdown()  # sends whatever is still waiting in the batch
    finally:
        server.shutdown()
        server.server_close()
    return requests_received


def test_finished_spans_are_sent_to_langfuse_signed_with_both_keys():
    login = base64.b64encode(b"pk-test:sk-test").decode()

    assert received_by_a_stand_in_langfuse("pk-test", "sk-test") == [
        ("/api/public/otel/v1/traces", f"Basic {login}")
    ]


def test_nothing_is_sent_unless_both_keys_are_set():
    assert received_by_a_stand_in_langfuse("", "") == []
    assert received_by_a_stand_in_langfuse("pk-test", "") == []
