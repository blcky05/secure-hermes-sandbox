# syntax=docker/dockerfile:1
# Env-only overlay (no files).
FROM scratch
COPY marker /usr/share/hermes-route-privacy
# The key below is a placeholder so Hermes starts. sanitizer-proxy (:5050/openai)
# drops it and injects the real key held on the host.
ENV OPENROUTER_API_KEY=sk-or-privacy-proxy-placeholder \
    OPENROUTER_BASE_URL=http://host.docker.internal:5050/openai/v1 \
    HERMES_LLM_BASE_URL=http://host.docker.internal:5050/openai/v1 \
    HERMES_AUX_BASE_URL=http://host.docker.internal:5050/openai/v1 \
    HERMES_MODELS_URL=http://host.docker.internal:5050/openai/v1/models \
    FIRECRAWL_API_URL=http://host.docker.internal:5050
