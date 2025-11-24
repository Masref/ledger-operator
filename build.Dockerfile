FROM ghcr.io/formancehq/base:22.04

RUN useradd --system --uid 65532 --home /nonexistent --shell /sbin/nologin controller
COPY manager /manager
RUN chown controller:controller /manager
USER 65532

ENV OTEL_SERVICE_NAME operator
ENTRYPOINT ["/manager"]