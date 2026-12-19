#!/usr/bin/env bash
# Push gói deploy/ lên thiết bị Android (KOReader) qua adb.
# An toàn: file settings chỉ push khi CHƯA tồn tại (không ghi đè dữ liệu người dùng).
set -euo pipefail
cd "$(dirname "$0")"

ADB="${ADB:-$HOME/bin/platform-tools/adb}"
SD="/sdcard/koreader"

"$ADB" get-state >/dev/null 2>&1 || { echo "ERROR: chưa nhận được thiết bị (adb devices)" >&2; exit 1; }
echo "device: $("$ADB" shell getprop ro.product.model | tr -d '\r')"

# 1) Tạo thư mục TRƯỚC khi mở app lần đầu
"$ADB" shell mkdir -p "$SD/patches" "$SD/icons" "$SD/fonts" "$SD/data/dict" "$SD/data/ambient" "$SD/settings"
echo "[1/11] mkdir OK"

# 2) Logo
"$ADB" push logo.png "$SD/logo.png" >/dev/null
echo "[2/11] logo.png OK"

# 3) Fonts
"$ADB" push fonts/. "$SD/fonts/" >/dev/null
echo "[3/11] fonts ($(ls fonts | wc -l) file) OK"

# 4) Từ điển
"$ADB" push data/dict/. "$SD/data/dict/" >/dev/null
echo "[4/11] dict ($(ls data/dict | wc -l) file) OK"

# 5) Icons + patches
"$ADB" push icons/. "$SD/icons/" >/dev/null
"$ADB" push patches/. "$SD/patches/" >/dev/null
echo "[5/11] icons ($(ls icons | wc -l)) + patches ($(ls patches | wc -l)) OK"

# 6) Settings — chỉ push nếu chưa có (nếu đã có thì BỎ QUA, báo để xử lý tay)
if "$ADB" shell "test -f $SD/settings.reader.lua" 2>/dev/null; then
    echo "[6/11] settings.reader.lua ĐÃ CÓ trên máy → bỏ qua (không ghi đè)"
else
    "$ADB" push settings.reader.lua "$SD/settings.reader.lua" >/dev/null
    echo "[6/11] settings.reader.lua pushed"
fi
if "$ADB" shell "test -f $SD/settings/cloudstorage.lua" 2>/dev/null; then
    echo "       settings/cloudstorage.lua ĐÃ CÓ → bỏ qua (không ghi đè)"
else
    "$ADB" push settings/cloudstorage.lua "$SD/settings/cloudstorage.lua" >/dev/null
    echo "       settings/cloudstorage.lua pushed"
fi

# 7) Plugin AI (my_ai) — CHỈ push code; settings.lua (chứa API key) không push đè
PLUGIN_DIR="$SD/plugins/my_ai.koplugin"
"$ADB" shell mkdir -p "$PLUGIN_DIR"
for f in _meta.lua main.lua ai.lua ai_config.lua ai_prompts.lua ai_user_prompts.lua \
         ai_actions.lua ai_window.lua settings.lua.example; do
    "$ADB" push "plugins/my_ai.koplugin/$f" "$PLUGIN_DIR/$f" >/dev/null
done
# flashcard.lua đã gỡ khỏi plugin — xoá bản cũ còn sót trên máy (push không tự xoá)
"$ADB" shell rm -f "$PLUGIN_DIR/flashcard.lua"
# prompts_user.lua (prompt cá nhân) + settings.lua (API key) là DỮ LIỆU người
# dùng trên máy → không có trong danh sách push, không bao giờ bị ghi đè.
if "$ADB" shell "test -f $PLUGIN_DIR/settings.lua" 2>/dev/null; then
    echo "[7/11] my_ai plugin pushed — settings.lua ĐÃ CÓ trên máy → giữ nguyên (key của máy)"
else
    echo "[7/11] my_ai plugin pushed — chưa có settings.lua, nhập key trong app (menu AI Gemini)"
fi
if "$ADB" shell "test -f $PLUGIN_DIR/prompts_user.lua" 2>/dev/null; then
    echo "       prompts_user.lua ĐÃ CÓ → giữ nguyên (prompt cá nhân của máy)"
fi

# 8) Plugin VLC (vlcplayer) — chỉ push code, không có dữ liệu người dùng
VLC_DIR="$SD/plugins/vlcplayer.koplugin"
"$ADB" shell mkdir -p "$VLC_DIR"
"$ADB" push plugins/vlcplayer.koplugin/_meta.lua "$VLC_DIR/_meta.lua" >/dev/null
"$ADB" push plugins/vlcplayer.koplugin/main.lua "$VLC_DIR/main.lua" >/dev/null
echo "[8/11] vlcplayer plugin pushed (2 file)"

# 9) Plugin Ambient Sound (V2) — code plugin + âm thanh offline
AMB_DIR="$SD/plugins/ambientsound.koplugin"
"$ADB" shell mkdir -p "$AMB_DIR" "$SD/data/ambient"
for f in _meta.lua main.lua jniplayer.lua; do
    "$ADB" push "plugins/ambientsound.koplugin/$f" "$AMB_DIR/$f" >/dev/null
done
"$ADB" push data/ambient/. "$SD/data/ambient/" >/dev/null
echo "[9/11] ambientsound plugin (3 file) + âm thanh ($(ls data/ambient/*.ogg | wc -l) ogg) pushed"

# 10) Menu order (tab "Chức năng" VLC + V2 âm thanh) — cấu hình do agent tạo, push đè
for f in filemanager_menu_order.lua reader_menu_order.lua; do
    "$ADB" push "settings/$f" "$SD/settings/$f" >/dev/null
    echo "[10/11] settings/$f pushed (tab Chức năng)"
done

# 11) Plugin TTS (V3) — chỉ push code; model Piper tải qua data/tts/ (fetch script)
TTS_DIR="$SD/plugins/tts.koplugin"
"$ADB" shell mkdir -p "$TTS_DIR" "$SD/data/tts"
for f in _meta.lua main.lua tts_sm.lua tts_text.lua tts_android.lua tts_piper.lua; do
    "$ADB" push "plugins/tts.koplugin/$f" "$TTS_DIR/$f" >/dev/null
done
echo "[11/11] tts plugin pushed (6 file)"

# 12) Plugin Viết (M1 chữ + M2 canvas) — CHỈ code; KHÔNG có file user-data
#     (dữ liệu vẽ nằm /sdcard/koreader/notes/ trên máy — không push/đè)
WN_DIR="$SD/plugins/writenote.koplugin"
"$ADB" shell mkdir -p "$WN_DIR"
for f in _meta.lua main.lua note_actions.lua note_hook.lua strokes.lua draw_store.lua \
         stylus.lua canvas.lua save_actions.lua; do
    "$ADB" push "plugins/writenote.koplugin/$f" "$WN_DIR/$f" >/dev/null
done
echo "writenote plugin pushed (9 file)"

echo "--- Kiểm tra lại trên máy:"
"$ADB" shell "ls -la $SD; echo '-- patches:'; ls $SD/patches; echo '-- fonts:'; ls $SD/fonts; echo '-- plugins:'; ls $SD/plugins" | tr -d '\r'
echo "PUSH_DONE"
