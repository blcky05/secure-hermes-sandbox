# syntax=docker/dockerfile:1
# Env-only overlay (no files).
FROM scratch
COPY marker /usr/share/hermes-route-privacy
ENV OPENROUTER_BASE_URL=http://host.docker.internal:4000/openai/v1 \
    HERMES_LLM_BASE_URL=http://host.docker.internal:4000/openai/v1 \
    HERMES_AUX_BASE_URL=http://host.docker.internal:4000/openai/v1 \
    HERMES_MODELS_URL=http://host.docker.internal:4000/openai/v1/models \
    FIRECRAWL_API_URL=http://host.docker.internal:5050
