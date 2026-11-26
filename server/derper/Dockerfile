# Tailscale'in resmi derper'i, kaynak koddan.
# Surumu istemcilerinizdeki Tailscale surumuyle eslestirin.
FROM golang:1.25-alpine AS build
ARG TS_VERSION=v1.104.7
ENV GOTOOLCHAIN=auto
RUN go install tailscale.com/cmd/derper@${TS_VERSION}

FROM alpine:3.22
COPY --from=build /go/bin/derper /usr/local/bin/derper
ENTRYPOINT ["/usr/local/bin/derper"]
