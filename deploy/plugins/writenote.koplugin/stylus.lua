--[[--
stylus.lua — adapter sự kiện bút cho canvas (logic thuần, test host được).

HỢP ĐỒNG với Input:registerStylusCallback (frontend/device/input.lua:473-525):
  - Callback nhận slot {slot, id, x, y, tool, timev} TRƯỚC gesture detection.
  - Return true → slot bị loại khỏi MTSlots → GestureDetector KHÔNG thấy contact
    đó (không tap/pan/swipe từ bút khi đang vẽ trong canvas).
  - routeStylusEvents chỉ gọi callback cho slot có tool PEN/ERASER/HIGHLIGHTER
    HOẶC slot.slot == pen_slot (main_finger_slot+4) — tức NGÓN TAY có id trùng
    pen_slot cũng lọt vào → PHẢI lọc lại theo tool, trả false cho ngón tay
    (vẽ ngón đi bằng gesture fallback ở dialog).

QUY TẮC dominance (tránh để GestureDetector kẹt contact):
  - Chốt tại DOWN: down trong canvas → dominate=true; ngoài → false.
  - MOVE/UP dùng dominance đã chốt (xem strokes.route).
  - Contact chưa từng thấy khi MỞ dialog (bút đang giữ từ trước) → rec ban đầu
    {active=false, dominated=false} → pass trọn đời contact (không kẹt).

Xử lý cancel (Android ACTION_CANCEL không gửi up cho callback):
  - id đổi → route tự cắt contact cũ.
  - nhảy tọa độ lớn → strokes.pen_move tự cắt (restart_gap).
  - dialog đóng → route_flush cắt mọi nét còn dang.

@module writenote.stylus
--]]

local Strokes = require("strokes")

local Stylus = {}

local TOOL_PEN, TOOL_ERASER, TOOL_HIGHLIGHTER = 1, 2, 3 -- Input.TOOL_TYPE_*

--- Đăng ký callback có sở hữu (bảo vệ callback đang có của bên khác).
-- @treturn table token cho Stylus.unregister
function Stylus.register(input, cb)
    local token = {
        input = input,
        prev = input.stylus_callback, -- có thể nil
        cb = cb,
    }
    input:registerStylusCallback(cb)
    return token
end

--- Hủy registration an toàn:
--  - nếu callback hiện tại vẫn là của mình → khôi phục bản cũ (hoặc unregister);
--  - nếu bên khác đã ghi đè trong lúc mình mở → KHÔNG đụng của họ.
function Stylus.unregister(token)
    if not token or not token.input then return false end
    local input = token.input
    if input.stylus_callback ~= token.cb then
        return false -- bên khác sở hữu giờ → giữ nguyên
    end
    if token.prev then
        input:registerStylusCallback(token.prev)
    else
        input:unregisterStylusCallback()
    end
    return true
end

--- Snapshot các slot ĐANG có contact tại thời điểm đăng ký (id >= 0).
-- Contact đang dở khi mở dialog → rec ban đầu pass (không dominate giữa chừng).
function Stylus.snapshot_active_slots(input)
    local pre = {}
    local slots = input and input.ev_slots
    if type(slots) == "table" then
        for k, v in pairs(slots) do
            if type(v) == "table" and type(v.id) == "number" and v.id >= 0 then
                pre[k] = true
                pre[v.slot or k] = true
            end
        end
    end
    return pre
end

--- Tạo adapter.
-- deps = {
--   is_open       : function → bool,
--   canvas_rect   : function → {x,y,w,h} (tọa độ MÀN) | nil (chưa paint),
--   canvas        : function → strokes canvas state,
--   route_state   : function → route state,
--   to_ref        : function(lx, ly) → rx, ry (canvas-local → tham chiếu),
--   on_action     : function(action, ev) → render,
--   pre_active    : table slot đang dở lúc mở (Stylus.snapshot_active_slots),
--   input         : Input (tùy chọn) — dùng ev_slots để phát hiện contact bị
--                   Android ACTION_CANCEL/resetState mà KHÔNG gửi "up".
-- }
-- @treturn table adapter {handle_slot=fn}
function Stylus.new(deps)
    local adapter = {}
    -- phiên ngón tay: 1 contact "finger" tại 1 lúc (bắt đầu TRONG canvas mới vẽ)
    local fstate = { active = false, x = nil, y = nil }
    adapter._fstate = fstate -- cho test

    local FINGER = "finger"

    local function finger_event(kind, rx, ry)
        return { kind = kind, slot = FINGER, x = rx, y = ry, inside = true }
    end

    -- Route 1 event NGAY trong adapter (dùng cho contact bị cancel: không thể
    -- trả về caller vì caller chỉ route kết quả handle_gesture).
    local function route_event(ev)
        local action = Strokes.route(deps.canvas(), deps.route_state(), ev)
        if action and action ~= "ignore" and deps.on_action then
            deps.on_action(action, { kind = ev.kind, x = ev.x, y = ev.y,
                inside = ev.inside })
        end
        return action
    end

    -- Slot còn contact sống? ev_slots[key].id >= 0 và đúng id của record.
    -- Android resetState() (ACTION_CANCEL) xoá id nhưng KHÔNG gọi callback
    -- "up" → record cũ sẽ kẹt nếu không đối chiếu ev_slots.
    local function slot_is_live(input, key, rec)
        local ev_slots = input and input.ev_slots
        local s = type(ev_slots) == "table" and ev_slots[key] or nil
        if type(s) ~= "table" or type(s.id) ~= "number" or s.id < 0 then
            return false
        end
        if rec and rec.id ~= nil and s.id ~= rec.id then return false end
        return true
    end

    -- Event "up" cho MỌI record đã chết (cancel / id đổi) — caller route theo
    -- thứ tự trả về. Không dùng timeout: chỉ tin trạng thái ev_slots thật.
    local function stale_up_events()
        local out = {}
        local input = deps.input
        if type(input) ~= "table" or type(input.ev_slots) ~= "table" then
            return out
        end
        local st = deps.route_state()
        for key, rec in pairs(st.slots) do
            if not slot_is_live(input, key, rec) then
                out[#out + 1] = {
                    kind = "up", slot = key,
                    x = rec.x or 0, y = rec.y or 0,
                    inside = rec.dominated == true,
                }
            end
        end
        return out
    end

    -- Đóng nét NGÓN đang dở (khi bút xuống giành quyền / touch mới thay contact
    -- cũ). Trả event "up" để caller route, hoặc nil nếu không có nét dở.
    local function end_finger_event()
        if not fstate.active then return nil end
        fstate.active = false
        return finger_event("up", fstate.x or 0, fstate.y or 0)
    end

    --- Xử lý gesture NGÓN TAY (fallback — stylus callback không nhận ngón tay;
    -- GestureDetector phát touch/pan/hold_pan/tap/swipe/… cho ngón).
    -- @string g loại gesture · @table pos {x,y} (màn hình) · @table|nil end_pos
    -- @treturn table|nil mảng route-event tọa độ THAM CHIẾU để caller feed Strokes.route
    function adapter:handle_gesture(g, pos, end_pos)
        if not deps.is_open() or type(g) ~= "string" or type(pos) ~= "table" then
            return nil
        end
        local rect = deps.canvas_rect()
        if not rect then return nil end

        local function to_ref(px, py)
            local lx, ly = px - rect.x, py - rect.y
            local inside = lx >= 0 and ly >= 0 and lx < rect.w and ly < rect.h
            local rx, ry = deps.to_ref(lx, ly)
            return rx, ry, inside
        end

        if g == "touch" then
            -- Contact down. Nếu contact CŨ chưa có "up" (Android cancel /
            -- resetState) → đóng nó TRƯỚC, rồi mới bắt đầu nét mới. Không
            -- dùng timeout: "touch" chỉ phát khi contact đầu tiên xuống, nên
            -- nếu fstate còn active thì contact cũ đã chết (bug B: tay→bút→tay
            -- đôi khi mất nét).
            local rx, ry, inside = to_ref(pos.x, pos.y)
            local events = {}
            for _, ev in ipairs(stale_up_events()) do
                events[#events + 1] = ev
            end
            local oldup = end_finger_event()
            if oldup then events[#events + 1] = oldup end
            if inside then
                fstate.active = true
                fstate.x, fstate.y = rx, ry
                events[#events + 1] = finger_event("down", rx, ry)
            end
            if #events == 0 then return nil end
            return events
        elseif g == "pan" or g == "hold_pan" then
            if not fstate.active then return nil end
            local rx, ry = to_ref(pos.x, pos.y)
            fstate.x, fstate.y = rx, ry
            return { finger_event("move", rx, ry) }
        elseif g == "pan_release" or g == "hold_release" or g == "hold_pan_release"
            or g == "tap" then
            -- tap = touch không di chuyển → kết thúc nét 1 điểm
            if not fstate.active then return nil end
            fstate.active = false
            local rx, ry = to_ref(pos.x, pos.y)
            fstate.x, fstate.y = rx, ry
            return { finger_event("up", rx, ry) }
        elseif g == "swipe" then
            -- vuốt nhanh: kết thúc tại điểm nhấc
            if not fstate.active then return nil end
            local ep = end_pos or pos
            local rx, ry = to_ref(ep.x, ep.y)
            fstate.active = false
            fstate.x, fstate.y = rx, ry
            return { finger_event("move", rx, ry), finger_event("up", rx, ry) }
        elseif g:find("^two_finger", 1) then
            -- 2 ngón: đóng nét dang (tránh kẹt contact)
            if not fstate.active then return nil end
            fstate.active = false
            local rx, ry = to_ref(pos.x, pos.y)
            fstate.x, fstate.y = rx, ry
            return { finger_event("up", rx, ry) }
        end
        return nil -- hold/swipe khác/pinch…: không vẽ, caller vẫn consume
    end

    function adapter:handle_slot(slot)
        if not deps.is_open() then return false end

        -- Lọc tool: chỉ bút/tẩy/highlighter. Ngón tay lọt qua pen_slot
        -- (routeStylusEvents:498) → trả false để gesture fallback xử lý.
        local tool = slot and slot.tool
        if tool ~= TOOL_PEN and tool ~= TOOL_ERASER and tool ~= TOOL_HIGHLIGHTER then
            return false
        end

        local rect = deps.canvas_rect()
        if not rect then return false end -- chưa paint lần đầu → không chiếm

        local st = deps.route_state()
        local key = slot.slot
        local rec = st.slots[key]
        if not rec and deps.pre_active and deps.pre_active[key] then
            -- contact đang dở từ trước khi dialog mở → pass trọn contact
            rec = { active = false, dominated = false, id = slot.id, tool = "pen" }
            st.slots[key] = rec
            deps.pre_active[key] = nil
        end

        -- Phân loại down/move/up
        local kind
        if slot.id == nil or slot.id < 0 then
            kind = "up"
        elseif rec then
            kind = "move" -- route tự xử lý id đổi giữa chừng
        else
            kind = "down"
        end

        local lx, ly = slot.x - rect.x, slot.y - rect.y
        local inside = lx >= 0 and ly >= 0 and lx < rect.w and ly < rect.h
        local rx, ry = deps.to_ref(lx, ly)

        -- Contact cũ cùng slot đổi id (bút nhấc không có up / cancel) → đóng
        -- contact cũ TRƯỚC khi xử lý down mới; đồng thời đóng nét NGÓN đang dở
        -- khi bút xuống. Nếu không, `any_other_active()` trong Strokes.route sẽ
        -- bỏ qua nét mới mãi cho tới khi canvas đóng (bug B).
        local id_changed = rec ~= nil and slot.id ~= nil and slot.id >= 0
            and rec.id ~= nil and slot.id ~= rec.id
        if kind == "down" or id_changed then
            for _, ev in ipairs(stale_up_events()) do
                route_event(ev)
            end
            local oldup = end_finger_event()
            if oldup then route_event(oldup) end
            rec = st.slots[key]
            if slot.id == nil or slot.id < 0 then
                kind = "up"
            elseif rec then
                kind = "move"
            else
                kind = "down"
            end
        end

        local action, dominate = Strokes.route(deps.canvas(), st, {
            kind = kind,
            slot = key,
            id = slot.id,
            x = rx,
            y = ry,
            inside = inside,
            tool = (tool == TOOL_ERASER) and "eraser" or nil,
        })
        if action and action ~= "ignore" and deps.on_action then
            deps.on_action(action, { kind = kind, x = rx, y = ry, inside = inside })
        end
        return dominate == true
    end

    return adapter
end

return Stylus
