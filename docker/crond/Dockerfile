FROM alpine:3.25.1
ENV BUSYBOX_VERSION=1.38.0-r10 \
    CURL_VERSION=8.24.0-r0
RUN apk update && apk add --no-cache busybox-suid=${BUSYBOX_VERSION} curl=${CURL_VERSION}
ENTRYPOINT [ "/usr/sbin/crond" ]
CMD [ "-f", "-L", "/dev/stdout" ]
