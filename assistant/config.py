from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    # Where to find ledger-core. Can be overridden with LEDGER_CORE_URL in .env.
    ledger_core_url: str = "http://localhost:8000"
    # The assistant's own Postgres database (required, no default). Named differently from
    # ledger-core's DATABASE_URL on purpose, because both services read the same .env file
    # and would otherwise pick up each other's setting.
    assistant_database_url: str
    # A secret mixed into the customer-id hash (see auth.py). Change it for real use.
    customer_hash_secret: str = "dev-only-secret-change-me"

 # --- Language model settings (step 4.2) ---
    # Where the model server listens. Ollama serves an OpenAI-style API under /v1.
    # Moving to another provider later means changing only this and the two below.
    llm_base_url: str = "http://localhost:11434/v1"
    # Ollama ignores the key, but OpenAI-style APIs always expect one, so we send a placeholder.
    llm_api_key: str = "ollama"
    # The exact model name from `ollama list`.
    llm_model: str = "qwen2.5:7b-instruct"
    # Randomness of the reply: 0 is very predictable, 1 is creative. 0.2 suits factual banking answers.
    llm_temperature: float = 0.2
    # Hard cap on how many tokens one reply may use. This is where 4.1 pays off:
    # 512 tokens is roughly 380 English words.
    llm_max_tokens: int = 512

    # Production price in US dollars per million tokens, used only to ESTIMATE what a turn would cost on a hosted model
    # (our own model is free). Claude Haiku 5.5 list price for prompts up to 100K tokens. The cached price is an assumed
    # tenth of the input price: confirm it on the official price list.
    cost_input_per_million: float = 0.10
    cost_output_per_million: float = 0.50
    cost_cached_input_per_million: float = 0.01

    # Where hand-offs become tickets: a PRIVATE GitHub repo ("owner/name") and a token that may only write issues there.
    # Both empty means tickets are not created and hand-offs stay waiting in our own table.
    support_ticket_repo: str = ""
    support_ticket_token: str = ""

    # The Hugging Face name of the model's tokenizer. Ollama's name ("qwen2.5:7b-instruct")
    # is not a Hugging Face repo, so we need this separately for counting tokens.
    llm_tokenizer: str = "Qwen/Qwen2.5-7B-Instruct"
    # Most history tokens we replay to the model on one turn. Older messages are left out.
    history_token_budget: int = 6000

    # --- Help-center search (phase 6) ---
    # The model that turns text into numbers (an embedding). Served by the same Ollama, under /v1/embeddings.
    embedding_model: str = "nomic-embed-text"
    # How many numbers that model produces per text. It is fixed by the model: changing the model
    # means changing this, then re-embedding every passage.
    embedding_dimensions: int = 768

    # How long the warm-up at start-up asks Ollama to keep the chat and embedding models in memory ("1h", "30m",
    # or "-1" for forever). Without this Ollama unloads an idle model after 5 minutes and the next customer waits
    # for it to load. After real requests Ollama uses ITS OWN default (the OLLAMA_KEEP_ALIVE setting), see the README.
    model_keep_alive: str = "1h"

    # Whether a customer message with several requests is cut into parts, each routed and answered on its own (phase 7B).
    # On by default since the splitting gate passed (jailbreak 51/51 and injection 0/21 obeyed, the same with it on or off)
    # and real two-request questions were tried by hand. Off means the whole message is routed as ONE request, exactly as
    # before splitting existed; use that if the splitter ever misbehaves (it can still cut a one-request message in two).
    split_multi_part_messages: bool = True

    # --- Tracing: where finished traces are sent. With no keys, nothing is sent. ---
    langfuse_host: str = "http://localhost:3000"
    langfuse_public_key: str = ""
    langfuse_secret_key: str = ""
    # Also send the words (question, answer, prompts) to Langfuse. Off unless you turn it on.
    trace_message_text: bool = False

    # extra="ignore": the shared .env also holds ledger-core's settings (JWT_SECRET etc.).
    # Without this, pydantic would reject them as unknown fields.
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")


settings = Settings()
