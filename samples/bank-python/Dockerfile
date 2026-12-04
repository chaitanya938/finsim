FROM python:3.12-slim AS builder
WORKDIR /build

COPY requirements-runtime.txt ./
RUN pip install --no-cache-dir --prefix=/install -r requirements-runtime.txt

FROM python:3.12-slim AS runtime
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PORT=9003
WORKDIR /app

COPY --from=builder /install /usr/local
COPY app.py ./

USER 10001:10001
EXPOSE 9003
CMD ["python", "app.py"]