-- Sinh tự động bởi gen-settings.sh — đừng chỉnh tay (secret đọc từ .env)
return {
    cs_servers = {
        {
            type = "ftp",
            name = "Kho sách",
            address = "ftp://khosach.duckdns.org:2123",
            username = "admin",
            password = "kho2026",
            url = "",
            order = 1,
        },
    },
    default_server = 1, -- mở thẳng vào "Kho sách" khi vào Cloud storage
}
