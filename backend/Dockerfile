# Mohalla API, milestone 1.
#
# The service is one Python file with no dependencies, so the image is just
# Python plus that file. It runs as a non-root user and keeps its SQLite
# database on a mounted volume.
FROM python:3.12-slim

WORKDIR /app
COPY app.py /app/app.py

RUN useradd --system --uid 10001 --create-home mohalla \
    && mkdir -p /data \
    && chown -R mohalla:mohalla /app /data

USER mohalla

ENV MOHALLA_DB=/data/mohalla.db \
    MOHALLA_HOST=0.0.0.0 \
    MOHALLA_PORT=8098 \
    PYTHONUNBUFFERED=1

EXPOSE 8098

HEALTHCHECK --interval=30s --timeout=5s --start-period=5s \
    CMD python3 -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8098/api/health', timeout=4).status == 200 else 1)"

CMD ["python3", "/app/app.py"]
