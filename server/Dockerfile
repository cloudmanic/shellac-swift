# Dockerfile
# Herdr Plus
#
# Created on 2026-12-11.
# Copyright (c) 2026 Cloudmanic Labs, LLC. All rights reserved.
#
# Builds the license server into a small image with nothing else in it.

FROM golang:1.27 AS build
WORKDIR /src
COPY go.mod main.go ./
RUN CGO_ENABLED=0 go build -trimpath -o /license-server .

FROM gcr.io/distroless/static-debian12
COPY --from=build /license-server /license-server
EXPOSE 8080
ENTRYPOINT ["/license-server"]
