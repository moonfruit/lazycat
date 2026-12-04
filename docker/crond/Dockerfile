FROM alpine:3.25.0
ENV BUSYBOX_VERSION=1.38.0-r9 \
    CURL_VERSION=8.23.0-r0
RUN apk update && apk add --no-cache busybox-suid=${BUSYBOX_VERSION} curl=${CURL_VERSION}
ENTRYPOINT [ "/usr/sbin/crond" ]
CMD [ "-f", "-L", "/dev/stdout" ]
