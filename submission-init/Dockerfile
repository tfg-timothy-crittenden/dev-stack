# Reuse the same PostgreSQL and MinIO client releases as the evaluation stack.
FROM pgsty/mc:RELEASE.2026-12-07T07-00-00Z@sha256:a06865b0188e26e91e710f38ade6025c71de209a90035607822f1518f949e6b9 AS minio-client
RUN cp "$(command -v mc)" /tmp/submission-mc

FROM postgres:16-alpine@sha256:cf78e76683b9ca8c5733cbbdce6c9262b45b6767934dd0a95e671f9a0fc20685
USER root
RUN apk add --no-cache bash curl python3
COPY --from=minio-client /tmp/submission-mc /usr/local/bin/mc
RUN mc --version
WORKDIR /workspace
COPY bootstrap.py seed-demo-users.sql /opt/submission-init/
ENTRYPOINT ["python3", "/opt/submission-init/bootstrap.py"]
