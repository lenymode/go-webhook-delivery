FROM golang:1.23-alpine AS build
WORKDIR /src
COPY go.mod go.sum* ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -o /out/api ./cmd/api && \
    CGO_ENABLED=0 go build -o /out/worker ./cmd/worker && \
    CGO_ENABLED=0 go build -o /out/receiver ./cmd/receiver && \
    CGO_ENABLED=0 go build -o /out/demo ./cmd/demo

FROM alpine:3.21
RUN apk add --no-cache ca-certificates
COPY --from=build /out/api /usr/local/bin/api
COPY --from=build /out/worker /usr/local/bin/worker
COPY --from=build /out/receiver /usr/local/bin/receiver
COPY --from=build /out/demo /usr/local/bin/demo
