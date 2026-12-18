import base64
import uuid

from opentelemetry.exporter.otlp.proto.http.trace_exporter import OTLPSpanExporter  # sends spans over HTTP
from opentelemetry.sdk.resources import Resource
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.id_generator import RandomIdGenerator
from opentelemetry.sdk.trace.export import BatchSpanProcessor                       # sends in the background

from assistant.config import Settings
from assistant.services.tracing import id_of_turn_being_started


# Uses our trace id as OpenTelemetry's trace id (both are 128-bit numbers), so a rating can find its trace later
class IdsMatchingOurTraces(RandomIdGenerator):
    def generate_trace_id(self) -> int:
        our_id = id_of_turn_being_started.get()
        return uuid.UUID(our_id).int if our_id else super().generate_trace_id()


# The app's tracer provider. It reports to Langfuse only when both keys are set.
def tracer_provider_reporting_to_langfuse(settings: Settings) -> TracerProvider:
    # "service.name" is the label these traces carry
    provider = TracerProvider(resource=Resource.create({"service.name": "assistant"}), id_generator=IdsMatchingOurTraces())
    if not (settings.langfuse_public_key and settings.langfuse_secret_key):
        return provider
    # Langfuse signs in with "public:secret", base64 encoded (standard Basic authentication)
    login = base64.b64encode(f"{settings.langfuse_public_key}:{settings.langfuse_secret_key}".encode()).decode()
    exporter = OTLPSpanExporter(
        endpoint=f"{settings.langfuse_host}/api/public/otel/v1/traces",
        headers={"Authorization": f"Basic {login}"},
    )
    # Batching means a customer's answer never waits for Langfuse, and a Langfuse outage cannot break a chat
    provider.add_span_processor(BatchSpanProcessor(exporter))
    return provider
