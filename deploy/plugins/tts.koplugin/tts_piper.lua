--[[--
tts_piper.lua — backend "piper": sherpa-onnx offline TTS (không cần engine máy).

- sherpa C API qua LuaJIT FFI (libsherpa-onnx-c-api.so + libonnxruntime.so
  trong APK — Android không cho dlopen file ngoài APK).
- Synth BẤT ĐỒNG BỘ qua libttsworker.so (pthread worker) — Generate() blocking
  nên KHÔNG được gọi từ Lua main thread (shim đã test host + device spike-C).
- Model + espeak-ng-data tại <datadir>/data/tts/{vi,en,zh}/ (on-demand).
- Âm lượng: phát wav qua JNIPlayer (jniplayer V2) — setVolume độc lập với
  ambient, cùng STREAM_MUSIC mix.

Backend interface cho tts_sm: submit / play / status / cancel_all / set_volume / close.
- submit(text) → TẠO job thật ngay (worker queue) — synth chạy trước khi play
  (prefetch tự nhiên).
- play(job, gens) → verify gen + status done → JNIPlayer phát wav.
- status(job) → worker status map: queued/running→"running", done→"done"…
- cancel_all() → worker clear (drop pending) + invalidate gen.

@module tts_piper
]]

local ffi = require("ffi")
local logger = require("logger")
local UIManager = require("ui/uimanager")

local M = {}

-- E2b.3a: datadir theo flavor. FULL/LITE KHÔNG set KO_HOME → chuỗi ra Y HỆT bản cũ
-- ("/sdcard/koreader/data/tts/"); elite set KO_HOME = app sandbox (android.lua).
-- Không dùng DataStorage vì host verify (lua5.1) không load được datastorage.
local TTS_DIR = (os.getenv("KO_HOME") or "/sdcard/koreader") .. "/data/tts/"

--- GIÂY (fts/1e6) — đo gap giữa các chunk (chẩn đoán "ngừng 1-2s rồi đọc tiếp")
local function now_s()
    return UIManager:getElapsedTimeSinceBoot() / 1e6
end

-- length_scale config lúc TẠO engine (Phase 2: 1.8 → 1.65 ≈ 205 tpm host đo).
-- speed per-job (shim _ex): 1.0 → dùng config này; ≠1 → sherpa eff_LS = 1/speed
-- (source v1.13.8 RunVitsPiperOrCoqui). Mapping UI% → shim:
--   speed = (UI%/100) / LENGTH_SCALE   (UI 100% → 1.0 → giữ nguyên config)
local LENGTH_SCALE = 1.65

local CDEF = [[
typedef struct { const char *model; const char *lexicon; const char *tokens; const char *data_dir;
  float noise_scale; float noise_scale_w; float length_scale; const char *dict_dir; } SherpaOnnxOfflineTtsVitsModelConfig;
typedef struct { const char *acoustic_model; const char *vocoder; const char *lexicon; const char *tokens;
  const char *data_dir; float noise_scale; float length_scale; const char *dict_dir; } SherpaOnnxOfflineTtsMatchaModelConfig;
typedef struct { const char *model; const char *voices; const char *tokens; const char *data_dir;
  float length_scale; const char *dict_dir; const char *lexicon; const char *lang; } SherpaOnnxOfflineTtsKokoroModelConfig;
typedef struct { const char *model; const char *voices; const char *tokens; const char *data_dir;
  float length_scale; } SherpaOnnxOfflineTtsKittenModelConfig;
typedef struct { const char *tokens; const char *encoder; const char *decoder; const char *vocoder;
  const char *data_dir; const char *lexicon; float feat_scale; float t_shift; float target_rms;
  float guidance_scale; } SherpaOnnxOfflineTtsZipvoiceModelConfig;
typedef struct { const char *lm_flow; const char *lm_main; const char *encoder; const char *decoder;
  const char *text_conditioner; const char *vocab_json; const char *token_scores_json;
  int32_t voice_embedding_cache_capacity; } SherpaOnnxOfflineTtsPocketModelConfig;
typedef struct { const char *duration_predictor; const char *text_encoder; const char *vector_estimator;
  const char *vocoder; const char *tts_json; const char *unicode_indexer; const char *voice_style;
} SherpaOnnxOfflineTtsSupertonicModelConfig;
typedef struct { SherpaOnnxOfflineTtsVitsModelConfig vits; int32_t num_threads; int32_t debug;
  const char *provider; SherpaOnnxOfflineTtsMatchaModelConfig matcha;
  SherpaOnnxOfflineTtsKokoroModelConfig kokoro; SherpaOnnxOfflineTtsKittenModelConfig kitten;
  SherpaOnnxOfflineTtsZipvoiceModelConfig zipvoice; SherpaOnnxOfflineTtsPocketModelConfig pocket;
  SherpaOnnxOfflineTtsSupertonicModelConfig supertonic; } SherpaOnnxOfflineTtsModelConfig;
typedef struct { SherpaOnnxOfflineTtsModelConfig model; const char *rule_fsts; int32_t max_num_sentences;
  const char *rule_fars; float silence_scale; } SherpaOnnxOfflineTtsConfig;
typedef struct { const float *samples; int32_t n; int32_t sample_rate; } SherpaOnnxGeneratedAudio;
typedef struct SherpaOnnxOfflineTts SherpaOnnxOfflineTts;
SherpaOnnxOfflineTts *SherpaOnnxCreateOfflineTts(const SherpaOnnxOfflineTtsConfig *config);
void SherpaOnnxDestroyOfflineTts(SherpaOnnxOfflineTts *tts);
int32_t SherpaOnnxOfflineTtsSampleRate(const SherpaOnnxOfflineTts *tts);
SherpaOnnxGeneratedAudio *SherpaOnnxOfflineTtsGenerate(const SherpaOnnxOfflineTts *tts, const char *text, int32_t sid, float speed);
void SherpaOnnxDestroyOfflineTtsGeneratedAudio(SherpaOnnxGeneratedAudio *audio);
int32_t SherpaOnnxWriteWave(const float *samples, int32_t n, int32_t sample_rate, const char *filename);
int tts_worker_init(void *tts);
int tts_worker_submit(const char *text, const char *out_path);
int tts_worker_submit_ex(const char *text, const char *out_path, float speed, int32_t sid);
int tts_worker_status(int job_id);
int tts_worker_pending(void);
void tts_worker_clear(void);
void tts_worker_shutdown(void);
]]

local cdef_done = false

local function load_lib(...)
    for i = 1, select("#", ...) do
        local name = select(i, ...)
        local ok, lib = pcall(ffi.load, name)
        if ok then return lib end
    end
    return nil
end

-- Model theo ngôn ngữ: {model=, tokens=, data_dir=, sid=} / zh: {model=, tokens=, lexicon=, rule_fsts=}
-- vi: ưu tiên model ĐA GIỌNG csa-v3 (5 giọng, sid 2 = nam "Quang Huy" — duyệt
-- 2026-11-17); thiếu file → fallback vais1000 (sid 0, hành vi cũ).
-- tokens-csa.txt PHẢI khớp phoneme_id_map của json model csa (161 symbol);
-- tokens.txt cũ chỉ có 154 → dùng sai là audio rác.
local VI_CSA = "vi_VN-csa-voice-piper-v3-medium.onnx"

local function file_exists(path)
    local f = io.open(path, "rb")
    if f then f:close() return true end
    return false
end

local function model_paths(lang)
    if lang == "zh" then
        local d = TTS_DIR .. "zh/"
        return {
            model = d .. "zh_CN-chaowen-medium.onnx",
            tokens = d .. "tokens.txt",
            lexicon = d .. "lexicon.txt",
            rule_fsts = d .. "date.fst," .. d .. "number.fst",
            sid = 0,
        }
    end
    local d = TTS_DIR .. lang .. "/"
    if lang == "vi" and file_exists(d .. VI_CSA) then
        return {
            model = d .. VI_CSA,
            tokens = d .. "tokens-csa.txt",
            data_dir = TTS_DIR .. "espeak-ng-data",
            sid = 2,        -- mặc định nam "Quang Huy" (đã test OK 2026-11-17)
            speakers = 5,   -- model đa giọng → cfg.sid (tts_voice) được nhận, clamp 0..4
        }
    end
    local name = (lang == "vi") and "vi_VN-vais1000-medium.onnx" or "en_US-libritts_r-medium.onnx"
    return {
        model = d .. name,
        tokens = d .. "tokens.txt",
        data_dir = TTS_DIR .. "espeak-ng-data",
        sid = 0,
    }
end

local Piper = {}
Piper.__index = Piper
-- True pause (Phase 1b): SM thấy supports_pause → pause giữ player + vị trí
-- phát, resume tiếp tục đúng chỗ (không resubmit/phát lại chunk).
Piper.supports_pause = true

--- Mở backend piper cho ngôn ngữ. Trả self hoặc nil, err.
-- cfg: { lang = "vi"|"en"|"zh", volume = 0..1 }
function M.open(cfg)
    cfg = cfg or {}
    local lang = cfg.lang or "vi"
    local self = setmetatable({}, Piper)
    self.lang = lang
    self.volume = cfg.volume or 0.8
    self.ui_speed = (type(cfg.speed) == "number" and cfg.speed > 0)
        and cfg.speed or 1.0     -- bội số UI (1.0 = 100%)
    self.jobs = {}       -- shim job_id -> {path=, player=, done=false, played=false}
    self.next_id = 1
    self.current = nil   -- job SM đang phát (pause/resume_current dùng)
    self._fin_t = nil    -- lúc chunk trước phát xong (đo gap)
    self._waits = 0      -- số tick liên tiếp "wait" (chẩn đoán synth trễ)
    self.gen_alive = true

    local sherpa = load_lib("libsherpa-onnx-c-api.so", "sherpa-onnx-c-api")
    if not sherpa then return nil, "load_sherpa_failed" end
    local worker = load_lib("libttsworker.so", "ttsworker")
    if not worker then return nil, "load_worker_failed" end
    if not cdef_done then
        ffi.cdef(CDEF)
        cdef_done = true
    end
    self.sherpa = sherpa
    self.worker = worker

    local paths = model_paths(lang)
    -- sid: chỉ model ĐA GIỌNG (paths.speakers) mới nhận cfg.sid (tts_voice) —
    -- clamp 0..4, giá trị sai → mặc định paths.sid. Model đơn giọng luôn 0
    -- (fallback vai1000/en/zh không có input sid trong graph).
    self.sid = paths.sid or 0
    if paths.speakers and type(cfg.sid) == "number"
            and cfg.sid >= 0 and cfg.sid < paths.speakers
            and cfg.sid == math.floor(cfg.sid) then
        self.sid = cfg.sid
    end
    -- Đa giọng? (cho main.lua đổi giọng LIVE — sid per-job qua submit_ex,
    -- KHÔNG cần close/reopen model: reopen = block main ~6s → ANR, xem ADB-TEST V3.11)
    self.speakers = paths.speakers
    for _, p in ipairs({ paths.model, paths.tokens }) do
        if not file_exists(p) then return nil, "missing_model:" .. p end
    end
    if paths.data_dir and not file_exists(paths.data_dir .. "/phondata")
        and not file_exists(paths.data_dir .. "phondata") then
        -- espeak-ng-data dir phải tồn tại (phondata là file chính)
        local f = io.open(paths.data_dir .. "/en_dict", "rb")
        if not f then return nil, "missing_espeak_data:" .. paths.data_dir end
        f:close()
    end

    -- dọn wav session trước (crash / pause đúng lúc worker còn đang synth →
    -- file sót không nằm trong jobs). pcall: host verify không có /sdcard.
    pcall(function()
        local p = io.popen('ls "' .. TTS_DIR .. '" 2>/dev/null')
        if not p then return end
        for f in p:lines() do
            if f:match("^job_%d+%.wav$") then os.remove(TTS_DIR .. f) end
        end
        p:close()
    end)

    local cfg_c = ffi.new("SherpaOnnxOfflineTtsConfig")
    cfg_c.model.vits.model = paths.model
    cfg_c.model.vits.tokens = paths.tokens
    if paths.data_dir then cfg_c.model.vits.data_dir = paths.data_dir end
    if paths.lexicon then cfg_c.model.vits.lexicon = paths.lexicon end
    cfg_c.model.vits.noise_scale = 0.667
    cfg_c.model.vits.noise_scale_w = 0.8
    -- Tốc độ đọc: đo host 2026-11-11 (39 từ, vais1000-medium):
    --   LS=1.0→272 tpm · 1.3→251 · 1.5→217 · 1.65→~205 (mục tiêu) · 1.8→192
    -- Speed UI (%): 50→119 · 75→167 · 100→203 · 125→246 · 135→~255 (bench host)
    cfg_c.model.vits.length_scale = LENGTH_SCALE
    cfg_c.model.num_threads = 2   -- Phase 2.6: RTF A5 ≈1 với 1 luồng → 2 luồng
                                  -- (CPU 8 nhân A5, worker chạy nền, UI không giật)
    cfg_c.model.debug = 0
    cfg_c.model.provider = "cpu"
    cfg_c.max_num_sentences = 3
    cfg_c.silence_scale = 1.0
    if paths.rule_fsts then
        -- rule_fsts nằm Ở CẤP OfflineTtsConfig (const char*)
        cfg_c.rule_fsts = paths.rule_fsts
    end

    local tts = self.sherpa.SherpaOnnxCreateOfflineTts(cfg_c)
    if tts == nil then return nil, "create_tts_failed" end
    self.tts = tts
    self.sample_rate = self.sherpa.SherpaOnnxOfflineTtsSampleRate(tts)

    local ret = self.worker.tts_worker_init(ffi.cast("void*", tts))
    if ret ~= 0 then
        self.sherpa.SherpaOnnxDestroyOfflineTts(tts)
        self.tts = nil
        return nil, "worker_init:" .. tostring(ret)
    end

    local JNIPlayer = require("jniplayer")
    self.JNIPlayer = JNIPlayer
    self.wav_dir = TTS_DIR
    logger.info("tts_piper: ready lang=" .. lang .. " sr=" .. tostring(self.sample_rate)
        .. " sid=" .. tostring(self.sid))
    return self
end

-- ==== backend interface cho tts_sm ====

function Piper:submit(text)
    if type(text) ~= "string" or text == "" then return nil end
    local id = self.next_id
    self.next_id = self.next_id + 1
    local path = self.wav_dir .. "job_" .. id .. ".wav"
    -- speed theo UI% (Phase 2): 100% → 1.0 (giữ config LENGTH_SCALE);
    -- khác → sherpa eff_LS = 1/speed = LENGTH_SCALE/ui → speed = ui/LENGTH_SCALE
    local m = self.ui_speed or 1.0
    local sp = 1.0
    if m ~= 1 then sp = m / LENGTH_SCALE end
    local job_id = self.worker.tts_worker_submit_ex(text, path, sp, self.sid or 0)
    if job_id < 1 then return nil end
    self.jobs[job_id] = { path = path, player = nil, played = false, sm_id = id }
    return job_id
end

--- Đổi tốc độ (Phase 2). m = bội số UI (0.5..1.35).
-- Áp cho các submit KẾ TIẾP — câu ĐÃ queue (prefetch sâu) giữ tốc độ cũ và
-- phát hết trước khi tốc độ mới có hiệu lực (chính sách 2026-11-19: chấp nhận
-- trễ ~3–5 câu để không cắt/đọc lại câu đang phát).
function Piper:set_speed(m)
    if type(m) ~= "number" or m ~= m or m <= 0 then return nil, "bad_speed" end
    self.ui_speed = m
    logger.info("tts_piper: set_speed ui=" .. string.format("%.0f%%", m * 100))
    return true
end

-- status: worker done NHƯNG player có thể vẫn đang phát → job đã kick
-- (played) phải phản ánh player, không phải worker (SM advance khi phát xong).
function Piper:status(job)
    local j = self.jobs[job]
    if not j then return "failed" end
    local st = self.worker.tts_worker_status(job)
    if st == 0 then return "running" end
    if st == 3 then return "skipped" end
    if st == 2 then return "failed" end
    -- st == 1: worker synth xong
    if j.played and j.player then
        if j.paused then return "running" end   -- true pause: đang giữ chỗ
        local playing = j.player:is_playing()
        if playing == true then return "running" end
        if playing == nil then return "failed" end
        -- player phát xong → ghi mốc đo gap + dọn wav (SM không play lại job
        -- này nữa; chặn tích tụ ~2MB/chunk khi đọc sách dài)
        if not self._fin_t then self._fin_t = now_s() end
        if j.path then os.remove(j.path); j.path = nil end
        return "done"      -- player phát xong
    end
    return "done"          -- chưa kick: sẵn sàng play()
end

-- Trả: true = kick phát | "wait" = chưa synth xong (giữ submitted, poll lại)
--      | false = stale/failed (SM drop)
function Piper:play(job, job_gen, cur_gen)
    if job_gen ~= cur_gen then return false end
    local j = self.jobs[job]
    if not j then return false end
    local st = self.worker.tts_worker_status(job)
    if st == 0 then
        -- còn synth → chờ, KHÔNG resubmit. Log khi chờ (chẩn đoán gap 1-2s:
        -- có dòng này = thủ phạm là SYNTH TRỄ trên máy yếu)
        self._waits = (self._waits or 0) + 1
        if self._waits == 1 or self._waits % 5 == 0 then
            logger.info("tts: synth wait #" .. self._waits
                .. " job=" .. tostring(job))
        end
        return "wait"
    end
    if st ~= 1 then
        -- 2 = worker báo lỗi synth → "error" (SM invalidate + đếm fail →
        -- fallback/dừng; audit H1: trước đây false = resubmit vô hạn)
        if st == 2 then return "error" end
        return false
    end

    -- release player các job ĐÃ PHÁT xong (giữ player prewarm của job
    -- chưa phát — pump() đã tạo sẵn) — chống leak MediaPlayer tích tụ
    for id, other in pairs(self.jobs) do
        if id ~= job and other.player and other.played then
            pcall(function() other.player:release() end)
            other.player = nil
        end
        -- Gap-fix 2026-11-19: dọn job đã phát xong (path nil + không player)
        -- — trước đây jobs tăng vô hạn khi đọc sách dài (pump quét O(n)/tick).
        if id ~= job and id ~= self.current and other.played
            and not other.player and not other.path then
            self.jobs[id] = nil
        end
    end

    -- player đã prewarm (pump) hoặc re-play → chỉ start, KHÔNG create+prepare
    -- (bỏ ~0.5-1s gap mỗi câu trên máy yếu — Phase 2.5)
    if j.player then
        j.paused = false
        j.played = true       -- BẮT BUỘC: nếu không, status() trả "done" ngay
                              -- → SM coi chunk phát xong = BỎ SÓT chunk
        local ok = j.player:play()
        if ok then
            self:_kick_done(job)
            return true
        end
        pcall(function() j.player:release() end)
        j.player = nil        -- rơi xuống tạo lại
        j.played = false
    end

    local p, err = self.JNIPlayer.create(j.path, { loop = false })
    if not p then
        logger.warn("tts_piper: player create failed", tostring(err))
        return "error"     -- SM invalidate + resubmit (không bỏ sót câu)
    end
    p:set_volume(self.volume)
    local ok = p:play()
    if not ok then
        p:release()
        return "error"
    end
    j.player = p
    j.played = true
    self:_kick_done(job)
    return true
end

--- Ghi nhận kick THÀNH CÔNG: đo gap so với lúc chunk trước phát xong.
-- gap ≥0.5s → log (kèm số tick "wait" trước đó = phân biệt synth-trễ vs
-- tick/prepare-trễ — chẩn đoán lỗi "ngừng 1-2s rồi đọc tiếp" trên A5).
function Piper:_kick_done(job)
    self.current = job
    self._waits = 0
    if self._fin_t then
        local gap = now_s() - self._fin_t
        if gap >= 0.3 then   -- ngưỡng hạ từ 0.5 (2026-11-19) — đo mọi boundary
            logger.info(string.format("tts_piper: gap=%.1fs job=%d", gap, job))
        end
        self._fin_t = nil
    end
end

-- Pre-create player cho job đã synth xong sớm (Phase 2.5 — chống gap
-- create+prepare ~0.5-1s mỗi câu). SM gọi mỗi tick qua hook backend.pump.
-- Gap-fix 2026-11-19: prewarm TỐI ĐA PUMP_MAX_PER_TICK job/tick (thay vì
-- chỉ 1) — máy RTF nhanh synth xong nhiều job cùng lúc → job kế LUÔN có
-- player sẵn → play() không bao giờ rơi vào create+prepare trên máy nào.
local PUMP_MAX_PER_TICK = 3

function Piper:pump()
    local cands = {}
    for id, j in pairs(self.jobs) do
        if not j.player and not j.played and j.path and j.paused ~= true
            and (not self.current or id ~= self.current) then
            if self.worker.tts_worker_status(id) == 1 then
                cands[#cands + 1] = { id = id, j = j }
            end
        end
    end
    if #cands == 0 then return end
    -- prewarm theo thứ tự chunk (sm_id nhỏ nhất trước)
    table.sort(cands, function(a, b)
        return (a.j.sm_id or 0) < (b.j.sm_id or 0)
    end)
    for i = 1, math.min(#cands, PUMP_MAX_PER_TICK) do
        local c = cands[i]
        local p = self.JNIPlayer.create(c.j.path, { loop = false })
        if p then
            p:set_volume(self.volume)
            c.j.player = p
        else
            logger.warn("tts_piper: prewarm failed job=" .. tostring(c.id))
        end
    end
end

-- ==== true pause (Phase 1b) — SM gọi khi backend.supports_pause ====
-- pause: giữ nguyên MediaPlayer + vị trí phát (không release, không synth lại).

function Piper:pause_current()
    local j = self.current and self.jobs[self.current]
    if j and j.player and j.played and not j.paused then
        local ok = j.player:pause()
        if ok then
            j.paused = true
            logger.info("tts_piper: pause_current job=" .. tostring(self.current))
            return true
        end
    end
    return false
end

function Piper:resume_current()
    local j = self.current and self.jobs[self.current]
    if j and j.paused and j.player then
        local ok = j.player:play()
        if ok then
            j.paused = false
            logger.info("tts_piper: resume_current job=" .. tostring(self.current))
            return true
        end
    end
    return false
end

-- Trạng thái "đang phát" cho SM: SM chỉ cần status(job) của playing job —
-- worker done KHÔNG ĐỒNG NGHĨA player đã phát xong. Override: SM dùng status
-- cho playing job → phải phản ánh player.isPlaying(). Xem ghi chú main.lua
-- (sm.tick poll thêm qua is_playing()).

function Piper:cancel_all()
    if self.worker then self.worker.tts_worker_clear() end
    for _, j in pairs(self.jobs) do
        if j.player then
            j.player:release()
            j.player = nil
        end
        j.played = false
        -- dọn wav của mọi job còn lại (prefetch/chưa phát/dừng giữa chừng)
        if j.path then os.remove(j.path); j.path = nil end
    end
    self.jobs = {}
    self.current = nil
    self._fin_t = nil
    self._waits = 0
end

function Piper:set_volume(v)
    if type(v) ~= "number" then return nil, "bad_volume" end
    if v < 0 then v = 0 elseif v > 1 then v = 1 end
    self.volume = v
    for _, j in pairs(self.jobs) do
        -- pcall: player có thể vừa release giữa chừng (audit N8)
        if j.player then pcall(function() j.player:set_volume(v) end) end
    end
    return true
end

function Piper:is_playing()
    for _, j in pairs(self.jobs) do
        if j.player then
            local ok = j.player:is_playing()
            if ok == true then return true end
        end
    end
    return false
end

function Piper:close()
    self:cancel_all()
    if self.worker then
        pcall(function() self.worker.tts_worker_shutdown() end)
        self.worker = nil
    end
    if self.sherpa and self.tts then
        pcall(function() self.sherpa.SherpaOnnxDestroyOfflineTts(self.tts) end)
        self.tts = nil
    end
    return true
end

-- Dùng cho verify host (test contract instance trực tiếp)
M._Piper = Piper

return M
