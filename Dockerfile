ARG ALPINE_VERSION=3.21
FROM alpine:${ALPINE_VERSION}

RUN apk add --no-cache postgresql-client curl file jq aws-cli

ADD run.sh /run.sh

VOLUME ["/data"]
CMD ["sh", "/run.sh"]
