-- Đồng hồ + thời tiết — mô-đun ô lớn (QSL7, thay Lịch/7 kỳ quan).
-- Chạy 100% qua ctx: text/store/invalidate/net; KHÔNG require KOReader trực tiếp.
return {
    id = "dongho",
    name = "Đồng hồ",
    version = "1.0",
    api = 1,
    slots = { "large", "small" },
    min_size = { w = 300, h = 300 },
    needs = { storage = true, network = true },
    icon = "cal",
    events = {},
}
