FROM python:3.12-slim-bookworm

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    KNOWLEDGE_ENGINE_HOME=/app \
    KNOWLEDGE_ENGINE_HOST=0.0.0.0 \
    KNOWLEDGE_ENGINE_PORT=3141 \
    PATH=/app/scripts:/opt/venv/bin:/usr/local/bin:/usr/bin:/bin

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        bash \
        ca-certificates \
        coreutils \
        curl \
        fd-find \
        findutils \
        gawk \
        git \
        grep \
        jq \
        ripgrep \
        sed \
    && ln -sf /usr/bin/fdfind /usr/local/bin/fd \
    && python -m venv /opt/venv \
    && /opt/venv/bin/python -m pip install --upgrade pip setuptools wheel \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY . /app

RUN /opt/venv/bin/pip install --no-cache-dir -e ".[all]" \
    && chmod +x /app/scripts/*.sh \
    && knowledge-engine stats >/tmp/knowledge-engine-stats.txt

EXPOSE 3141
CMD ["knowledge-engine-server"]
