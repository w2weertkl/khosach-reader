# Image verify gate cho dự án koreader — build 1 lần, bỏ `apk add` ~5–10s mỗi lần chạy verify.
#   docker build -t khosach-verify:1 deploy/verify/
# verify.sh tự build nếu image chưa có; build fail → fallback alpine + apk add (code cũ).
FROM alpine:latest
RUN apk add --no-cache lua5.1 lua5.1-lpeg lua-json4
