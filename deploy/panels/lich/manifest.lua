-- Lịch — mô-đun thử API ô lớn (DACTAC-API-SLOT-V1 §2g.1).
-- Chạy 100% qua ctx: theme/store/invalidate/emit; KHÔNG require KOReader trực tiếp.
return {
    id = "lich",
    name = "Lịch",
    version = "1.0",
    api = 1,
    slots = { "large", "small" },
    min_size = { w = 300, h = 300 },
    needs = { storage = true, pen = true },
    icon = "cal",
    events = { "book:opened" },
}
