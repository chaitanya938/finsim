FROM golang:1.25-alpine AS builder
WORKDIR /src

COPY go.mod ./
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/bank-go .

FROM alpine:3.22 AS runtime
RUN addgroup -S -g 10001 finsim && adduser -S -D -H -u 10001 -G finsim finsim
COPY --from=builder --chown=10001:10001 /out/bank-go /usr/local/bin/bank-go

USER 10001:10001
EXPOSE 9004
ENTRYPOINT ["/usr/local/bin/bank-go"]