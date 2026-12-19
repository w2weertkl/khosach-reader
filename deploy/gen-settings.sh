#!/usr/bin/env bash
# Sinh deploy/settings/cloudstorage.lua từ deploy/.env (không ghi secret ra file khác).
set -euo pipefail
cd "$(dirname "$0")"

[ -f .env ] || { echo "ERROR: .env not found" >&2; exit 1; }
# shellcheck disable=SC1091
source .env

mkdir -p settings
cat > settings/cloudstorage.lua <<EOF
-- Sinh tự động bởi gen-settings.sh — đừng chỉnh tay (secret đọc từ .env)
return {
    cs_servers = {
        {
            type = "ftp",
            name = "${FTP_NAME}",
            address = "${FTP_ADDRESS}",
            username = "${FTP_USERNAME}",
            password = "${FTP_PASSWORD}",
            url = "${FTP_START_FOLDER}",
            order = 1,
        },
    },
    default_server = 1, -- mở thẳng vào "Kho sách" khi vào Cloud storage
}
EOF
chmod 600 settings/cloudstorage.lua
echo "OK: wrote settings/cloudstorage.lua"
