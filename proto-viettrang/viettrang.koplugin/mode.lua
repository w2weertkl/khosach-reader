--[[--
mode.lua — state machine cho chế độ viết (THUẦN, host test được).

Hợp đồng UX (đã chốt với chủ dự án — P0/P1 + AMENDMENT P2b 2026-11-16):
  - Mặc định = ĐỌC (writing=false) mỗi khi mở sách.
  - Nút bút = CÔNG TẮC TỔNG của cả tính năng: bật (menu hoặc nút) → writing=true,
    tool="pen", nút tự hiện; bấm nút bút khi đang bật → TẮT HẲN (kể cả đang tẩy).
  - Nút tẩy + thanh cỡ nét = tính năng CON, chỉ hiện/hoạt động khi writing=true.
    Nút tẩy chuyển tool bút↔tẩy (không tự bật/tắt tính năng).
  - Ẩn nút khi đang bật → tắt viết luôn (vẫn cho ẩn, không kẹt), tool về pen.
  - Nút bút sáng = tính năng ĐANG BẬT (bất kể tool); nút tẩy sáng = tool=="eraser".
  - Khi tắt viết: trả nguyên toàn bộ hành vi đọc sách cũ (tẩy/thanh cỡ tắt theo).

Không require UI/KOReader — thuần data + transition.

@module viettrang.mode
--]]

local Mode = {}

Mode.TOOLS = { pen = true, eraser = true }

Mode.DEFAULT = {
    writing = false,
    button_visible = false, -- mặc định ẩn; user mở từ menu
    tool = "pen",           -- tính năng con hiện hành (chỉ có nghĩa khi writing)
    bar_expanded = true,    -- P2c: thanh cỡ mở rộng 5 ô / thu gọn 1 ô (transient)
    shrink = true,          -- S2: thu nhỏ2× + làm mượt nét NGÓN (nilOrTrue — bật mặc định)
}

-- Trạng thái mới từ trạng thái mặc định (mỗi lần mở sách)
function Mode.fresh()
    return {
        writing = Mode.DEFAULT.writing,
        button_visible = Mode.DEFAULT.button_visible,
        tool = Mode.DEFAULT.tool,
        bar_expanded = Mode.DEFAULT.bar_expanded,
        shrink = Mode.DEFAULT.shrink,
    }
end

-- Hợp lệ?
function Mode.isValid(st)
    return type(st) == "table"
        and type(st.writing) == "boolean"
        and type(st.button_visible) == "boolean"
        and Mode.TOOLS[st.tool] == true
        and type(st.bar_expanded) == "boolean"
end

-- Bật/tắt viết (CÔNG TẮC TỔNG — nút bút / menu). Trả state mới + lý do.
-- Bật → nút tự hiện + tool="pen" (menu "Bật/tắt viết" = ý định bút).
-- Tắt → tool về "pen" (mọi tính năng con tắt theo writing=false).
-- Thanh cỡ luôn RESET mở rộng (lần bật sau thấy đủ 5 ô để chọn).
function Mode.setWriting(st, on)
    if not Mode.isValid(st) then return nil, "bad_state" end
    local new = {
        writing = on and true or false,
        button_visible = st.button_visible,
        tool = Mode.DEFAULT.tool,
        bar_expanded = true,
        -- S2: MỞ pen → resize+smooth ngón LUÔN bật lại (dù trước đó đã tắt);
        -- tắt pen thì giữ nguyên giá trị (lần bật sau reset anyway).
        shrink = on and true or st.shrink,
    }
    if new.writing then
        new.button_visible = true -- luôn thấy nút khi đang viết
    end
    return new, nil
end

function Mode.toggleWriting(st)
    if not Mode.isValid(st) then return nil, "bad_state" end
    return Mode.setWriting(st, not st.writing)
end

-- Chuyển tool bút↔tẩy (nút tẩy). CHỈ khi đang viết — tắt bút rồi thì không
-- có tính năng con nào để chuyển (nút tẩy cũng không hiện).
-- Đổi tool → thanh cỡ MỞ rộng lại (5 ô của tool mới để chọn).
function Mode.setTool(st, tool)
    if not Mode.isValid(st) then return nil, "bad_state" end
    if not st.writing then return nil, "not_writing" end
    if not Mode.TOOLS[tool] then return nil, "bad_tool" end
    return { writing = true, button_visible = st.button_visible, tool = tool,
             bar_expanded = true, shrink = st.shrink }, nil
end

-- P2c: chọn cỡ xong → THU GỌN thanh còn 1 ô (chip cỡ hiện tại).
function Mode.pickSize(st)
    if not Mode.isValid(st) then return nil, "bad_state" end
    return { writing = st.writing, button_visible = st.button_visible,
             tool = st.tool, bar_expanded = false, shrink = st.shrink }, nil
end

-- P2c: bấm chip → đảo mở rộng/thu gọn thanh cỡ.
function Mode.toggleBar(st)
    if not Mode.isValid(st) then return nil, "bad_state" end
    return { writing = st.writing, button_visible = st.button_visible,
             tool = st.tool, bar_expanded = not st.bar_expanded,
             shrink = st.shrink }, nil
end

-- Hiện/ẩn nút. Đang viết mà ẩn → tắt viết luôn (vẫn cho ẩn, không kẹt).
-- Trả state mới + "also_stopped_writing" khi bị tắt kèm theo.
function Mode.setButtonVisible(st, visible)
    if not Mode.isValid(st) then return nil, "bad_state" end
    local new = { writing = st.writing, button_visible = visible and true or false,
                  tool = st.tool, bar_expanded = st.bar_expanded,
                  shrink = st.shrink }
    if not new.button_visible and new.writing then
        new.writing = false
        new.tool = Mode.DEFAULT.tool
        new.bar_expanded = true
        return new, "also_stopped_writing"
    end
    return new, nil
end

-- S2: bật/tắt "thu nhỏ2× + làm mượt nét ngón" (CHỈ khi đang viết).
-- Giá trị KHÔNG lưu settings — bật lại mỗi lần mở pen (hợp đồng 2026-11-26).
function Mode.setShrink(st, on)
    if not Mode.isValid(st) then return nil, "bad_state" end
    if not st.writing then return nil, "not_writing" end
    return { writing = true, button_visible = st.button_visible, tool = st.tool,
             bar_expanded = st.bar_expanded, shrink = on and true or false }, nil
end

-- Cờ S2 có bật không (nil = bật — nilOrTrue, mặc định production).
function Mode.shrinkEnabled(st)
    return type(st) == "table" and st.shrink ~= false
end

-- Trạng thái vẽ nút: có hiện không + có "sáng" (đang viết) không.
-- Hiện nút ≠ đang viết (chính sách của chủ dự án).
function Mode.buttonAppearance(st)
    if not Mode.isValid(st) then return false, false end
    return st.button_visible, st.writing
end

-- Serialize/deserialize settings (chỉ button_visible — không bao giờ chứa dữ liệu
-- sách; writing/tool fresh mỗi sách; cỡ nét/cỡ tẩy là setting global riêng ở main).
function Mode.toSettings(st)
    if not Mode.isValid(st) then return {} end
    return { button_visible = st.button_visible }
end

function Mode.fromSettings(t)
    local st = Mode.fresh()
    if type(t) == "table" and type(t.button_visible) == "boolean" then
        st.button_visible = t.button_visible
    end
    return st
end

return Mode
