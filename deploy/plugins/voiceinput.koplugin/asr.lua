--[[--
asr.lua — nhận dạng offline tiếng Việt qua sherpa-onnx C API (LuaJIT FFI).

- libsherpa-onnx-c-api.so ĐÃ trong APK (deploy/native/arm64-v8a/ — cùng .so với
  TTS piper, version 1.13.8). KHÔNG cần .so mới.
- CDEF: copy nguyên struct từ header tag v1.13.8 (plan §1.4.1 — KHÔNG tự đoán
  thứ tự field: sub-config phình mỗi release → lệch 8 byte = crash).
  Guard: SherpaOnnxGetVersionStr() == "1.13.8" + sizeof(RecognizerConfig)==608.
- Model: <datadir>/data/asr/ (zipformer-vi-30M-int8, 32MB — plan F1).
- Recognizer = lazy-cache (tạo 1 lần, giữ tới close) — CreateOfflineRecognizer
  block ~0.5-1s → PHẢI chạy sau InfoMessage + forceRePaint + scheduleIn
  (pattern chống ANR tts/main.lua:948-974).
- Decode: mỗi utterance 1 stream mới (offline KHÔNG có Reset/IsEndpoint) →
  DestroyOfflineStream mỗi lượt.

@module asr
]]

local ffi = require("ffi")
local logger = require("logger")

local M = {}

-- E2b.3a: datadir theo flavor. FULL/LITE KHÔNG set KO_HOME → chuỗi ra Y HỆT bản cũ
-- ("/sdcard/koreader/data/asr/"); elite set KO_HOME = app sandbox (android.lua).
-- Không dùng DataStorage vì host verify (lua5.1) không load được datastorage.
local ASR_DIR = (os.getenv("KO_HOME") or "/sdcard/koreader") .. "/data/asr/"
local EXPECTED_VERSION = "1.13.8"
local EXPECTED_SIZEOF = 608 -- host chốt G2 (lua5.1+ffi trên header v1.13.8)

local CDEF = [[
/* AUTO-GEN từ c-api.h tag v1.13.8 — KHÔNG sửa tay (gen-asr-cdef.py) */
typedef struct SherpaOnnxFeatureConfig {
  /** Sample rate expected by the model, for example 16000. */
  int32_t sample_rate;

  /** Feature dimension expected by the model, for example 80. */
  int32_t feature_dim;
} SherpaOnnxFeatureConfig;

typedef struct SherpaOnnxHomophoneReplacerConfig {
  /** Unused legacy field kept for ABI compatibility. */
  const char *dict_dir;
  /** Path to the lexicon used by the homophone replacer. */
  const char *lexicon;
  /** Path to the replacement rule FST file. */
  const char *rule_fsts;
} SherpaOnnxHomophoneReplacerConfig;

typedef struct SherpaOnnxOfflineTransducerModelConfig {
  /** Path to the encoder ONNX model. */
  const char *encoder;
  /** Path to the decoder ONNX model. */
  const char *decoder;
  /** Path to the joiner ONNX model. */
  const char *joiner;
} SherpaOnnxOfflineTransducerModelConfig;

typedef struct SherpaOnnxOfflineParaformerModelConfig {
  /** Path to the ONNX model. */
  const char *model;
} SherpaOnnxOfflineParaformerModelConfig;

typedef struct SherpaOnnxOfflineNemoEncDecCtcModelConfig {
  /** Path to the ONNX model. */
  const char *model;
} SherpaOnnxOfflineNemoEncDecCtcModelConfig;

typedef struct SherpaOnnxOfflineWhisperModelConfig {
  /** Path to the encoder ONNX model. */
  const char *encoder;
  /** Path to the decoder ONNX model. */
  const char *decoder;
  /** Optional language hint, for example "en" or "zh". */
  const char *language;
  /** Optional Whisper task such as "transcribe" or "translate". */
  const char *task;
  /** Number of tail padding frames appended internally. */
  int32_t tail_paddings;

  /** Non-zero to enable token-level timestamps when supported by the model. */
  int32_t enable_token_timestamps;

  /** Non-zero to enable Whisper segment-level timestamps. */
  int32_t enable_segment_timestamps;
} SherpaOnnxOfflineWhisperModelConfig;

typedef struct SherpaOnnxOfflineCanaryModelConfig {
  /** Path to the encoder ONNX model. */
  const char *encoder;
  /** Path to the decoder ONNX model. */
  const char *decoder;
  /** Source language hint. */
  const char *src_lang;
  /** Target language hint. */
  const char *tgt_lang;
  /** Non-zero to enable punctuation and capitalization when supported. */
  int32_t use_pnc;
} SherpaOnnxOfflineCanaryModelConfig;

typedef struct SherpaOnnxOfflineCohereTranscribeModelConfig {
  /** Path to the encoder ONNX model. */
  const char *encoder;
  /** Path to the decoder ONNX model. */
  const char *decoder;
  /** Optional language hint, for example "en" or "zh". */
  const char *language;
  /** Non-zero to enable punctuation. */
  int32_t use_punct;
  /** Non-zero to enable inverse text normalization. */
  int32_t use_itn;
} SherpaOnnxOfflineCohereTranscribeModelConfig;

typedef struct SherpaOnnxOfflineFireRedAsrModelConfig {
  /** Path to the encoder ONNX model. */
  const char *encoder;
  /** Path to the decoder ONNX model. */
  const char *decoder;
} SherpaOnnxOfflineFireRedAsrModelConfig;

typedef struct SherpaOnnxOfflineFireRedAsrCtcModelConfig {
  /** Path to the ONNX model. */
  const char *model;
} SherpaOnnxOfflineFireRedAsrCtcModelConfig;

typedef struct SherpaOnnxOfflineMoonshineModelConfig {
  /** Path to the preprocessor ONNX model. */
  const char *preprocessor;
  /** Path to the encoder ONNX model. */
  const char *encoder;
  /** Path to the uncached decoder ONNX model. */
  const char *uncached_decoder;
  /** Path to the cached decoder ONNX model. */
  const char *cached_decoder;
  /** Path to the merged decoder ONNX model. */
  const char *merged_decoder;
} SherpaOnnxOfflineMoonshineModelConfig;

typedef struct SherpaOnnxOfflineTdnnModelConfig {
  /** Path to the ONNX model. */
  const char *model;
} SherpaOnnxOfflineTdnnModelConfig;

typedef struct SherpaOnnxOfflineLMConfig {
  /** Path to the language model. */
  const char *model;
  /** Interpolation scale for the language model. */
  float scale;
} SherpaOnnxOfflineLMConfig;

typedef struct SherpaOnnxOfflineSenseVoiceModelConfig {
  /** Path to the ONNX model. */
  const char *model;
  /** Optional language hint. */
  const char *language;
  /** Non-zero to enable inverse text normalization. */
  int32_t use_itn;
} SherpaOnnxOfflineSenseVoiceModelConfig;

typedef struct SherpaOnnxOfflineDolphinModelConfig {
  /** Path to the ONNX model. */
  const char *model;
} SherpaOnnxOfflineDolphinModelConfig;

typedef struct SherpaOnnxOfflineZipformerCtcModelConfig {
  /** Path to the ONNX model. */
  const char *model;
} SherpaOnnxOfflineZipformerCtcModelConfig;

typedef struct SherpaOnnxOfflineWenetCtcModelConfig {
  /** Path to the ONNX model. */
  const char *model;
} SherpaOnnxOfflineWenetCtcModelConfig;

typedef struct SherpaOnnxOfflineOmnilingualAsrCtcModelConfig {
  /** Path to the ONNX model. */
  const char *model;
} SherpaOnnxOfflineOmnilingualAsrCtcModelConfig;

typedef struct SherpaOnnxOfflineFunASRNanoModelConfig {
  /** Path to the encoder adaptor. */
  const char *encoder_adaptor;
  /** Path to the LLM ONNX model. */
  const char *llm;
  /** Path to the embedding model. */
  const char *embedding;
  /** Path to the tokenizer file. */
  const char *tokenizer;
  /** System prompt. */
  const char *system_prompt;
  /** User prompt. */
  const char *user_prompt;
  /** Maximum number of generated tokens. */
  int32_t max_new_tokens;
  /** Sampling temperature. */
  float temperature;
  /** Top-p sampling threshold. */
  float top_p;
  /** Random seed. */
  int32_t seed;
  /** Optional language hint. */
  const char *language;
  /** Non-zero to enable inverse text normalization. */
  int32_t itn;
  /** Optional hotwords text. */
  const char *hotwords;
} SherpaOnnxOfflineFunASRNanoModelConfig;

typedef struct SherpaOnnxOfflineQwen3ASRModelConfig {
  /** Path to the conv-frontend ONNX model. */
  const char *conv_frontend;
  /** Path to the encoder ONNX model. */
  const char *encoder;
  /** Path to the decoder ONNX model (with KV cache). */
  const char *decoder;
  /** Path to the tokenizer directory (e.g. containing `vocab.json`). */
  const char *tokenizer;
  /** Maximum total sequence length supported by the model. */
  int32_t max_total_len;
  /** Maximum number of new tokens to generate. */
  int32_t max_new_tokens;
  /** Sampling temperature. */
  float temperature;
  /** Top-p (nucleus) sampling threshold. */
  float top_p;
  /** Random seed for reproducible sampling. */
  int32_t seed;
  /** Optional comma-separated hotwords (UTF-8, ASCII ','), e.g. @c
   * "foo,bar,baz". */
  const char *hotwords;
} SherpaOnnxOfflineQwen3ASRModelConfig;

typedef struct SherpaOnnxOfflineMedAsrCtcModelConfig {
  /** Path to the ONNX model. */
  const char *model;
} SherpaOnnxOfflineMedAsrCtcModelConfig;

typedef struct SherpaOnnxOfflineModelConfig {
  /** Non-streaming transducer model files. */
  SherpaOnnxOfflineTransducerModelConfig transducer;
  /** Non-streaming Paraformer model files. */
  SherpaOnnxOfflineParaformerModelConfig paraformer;
  /** Non-streaming NeMo CTC model files. */
  SherpaOnnxOfflineNemoEncDecCtcModelConfig nemo_ctc;
  /** Whisper model files and options. */
  SherpaOnnxOfflineWhisperModelConfig whisper;
  /** TDNN model files. */
  SherpaOnnxOfflineTdnnModelConfig tdnn;

  /** Path to the tokens file. */
  const char *tokens;
  /** Number of backend threads. */
  int32_t num_threads;
  /** Non-zero to print debug information. */
  int32_t debug;
  /** Execution provider, for example "cpu" or "cuda". */
  const char *provider;
  /** Optional explicit model type override. */
  const char *model_type;
  /** Modeling unit, such as "cjkchar", "bpe", or "cjkchar+bpe". */
  const char *modeling_unit;
  /** Path to the BPE vocabulary file when BPE is used. */
  const char *bpe_vocab;
  /** Path to the TeleSpeech CTC model. */
  const char *telespeech_ctc;
  /** SenseVoice configuration. */
  SherpaOnnxOfflineSenseVoiceModelConfig sense_voice;
  /** Moonshine configuration. */
  SherpaOnnxOfflineMoonshineModelConfig moonshine;
  /** FireRedAsr configuration. */
  SherpaOnnxOfflineFireRedAsrModelConfig fire_red_asr;
  /** Dolphin configuration. */
  SherpaOnnxOfflineDolphinModelConfig dolphin;
  /** Zipformer CTC configuration. */
  SherpaOnnxOfflineZipformerCtcModelConfig zipformer_ctc;
  /** Canary configuration. */
  SherpaOnnxOfflineCanaryModelConfig canary;
  /** WeNet CTC configuration. */
  SherpaOnnxOfflineWenetCtcModelConfig wenet_ctc;
  /** Omnilingual CTC configuration. */
  SherpaOnnxOfflineOmnilingualAsrCtcModelConfig omnilingual;
  /** MedASR configuration. */
  SherpaOnnxOfflineMedAsrCtcModelConfig medasr;
  /** FunASR Nano configuration. */
  SherpaOnnxOfflineFunASRNanoModelConfig funasr_nano;
  /** FireRedAsr CTC configuration. */
  SherpaOnnxOfflineFireRedAsrCtcModelConfig fire_red_asr_ctc;
  /** Qwen3-ASR configuration. */
  SherpaOnnxOfflineQwen3ASRModelConfig qwen3_asr;
  /** Cohere Transcribe configuration. */
  SherpaOnnxOfflineCohereTranscribeModelConfig cohere_transcribe;
} SherpaOnnxOfflineModelConfig;

typedef struct SherpaOnnxOfflineRecognizerConfig {
  /** Feature extraction settings. */
  SherpaOnnxFeatureConfig feat_config;
  /** Offline model configuration. */
  SherpaOnnxOfflineModelConfig model_config;
  /** Optional language model configuration. */
  SherpaOnnxOfflineLMConfig lm_config;

  /** Decoding method, for example "greedy_search" or "modified_beam_search". */
  const char *decoding_method;
  /** Number of active paths for modified beam search. */
  int32_t max_active_paths;

  /** Path to a hotwords file. */
  const char *hotwords_file;

  /** Bonus score added to each hotword token. */
  float hotwords_score;
  /** Path to punctuation or text-processing rule FSTs. */
  const char *rule_fsts;
  /** Path to FAR archives used by text-processing rules. */
  const char *rule_fars;
  /** Optional blank penalty applied during decoding. */
  float blank_penalty;

  /** Optional homophone replacement configuration. */
  SherpaOnnxHomophoneReplacerConfig hr;
} SherpaOnnxOfflineRecognizerConfig;

/* #entry: SherpaOnnxOfflineRecognizerConfig — sizeof chốt bằng snippet host */

typedef struct SherpaOnnxOfflineRecognizerResult {
  const char *text;
  float *timestamps;
  int32_t count;
  const char *tokens;
  const char *const *tokens_arr;
  const char *json;
  const char *lang;
  const char *emotion;
  const char *event;
  float *durations;
  float *ys_log_probs;
  const float *segment_timestamps;
  const float *segment_durations;
  const char *segment_texts;
  const char *const *segment_texts_arr;
  int32_t segment_count;
} SherpaOnnxOfflineRecognizerResult;

typedef struct SherpaOnnxOfflineRecognizer SherpaOnnxOfflineRecognizer;
typedef struct SherpaOnnxOfflineStream SherpaOnnxOfflineStream;
const char *SherpaOnnxGetVersionStr(void);
SherpaOnnxOfflineRecognizer *SherpaOnnxCreateOfflineRecognizer(const SherpaOnnxOfflineRecognizerConfig *config);
void SherpaOnnxDestroyOfflineRecognizer(const SherpaOnnxOfflineRecognizer *recognizer);
const SherpaOnnxOfflineStream *SherpaOnnxCreateOfflineStream(const SherpaOnnxOfflineRecognizer *recognizer);
void SherpaOnnxDestroyOfflineStream(const SherpaOnnxOfflineStream *stream);
void SherpaOnnxAcceptWaveformOffline(const SherpaOnnxOfflineStream *stream, int32_t sample_rate, const float *samples, int32_t n);
void SherpaOnnxDecodeOfflineStream(const SherpaOnnxOfflineRecognizer *recognizer, const SherpaOnnxOfflineStream *stream);
const SherpaOnnxOfflineRecognizerResult *SherpaOnnxGetOfflineStreamResult(const SherpaOnnxOfflineStream *stream);
void SherpaOnnxDestroyOfflineRecognizerResult(const SherpaOnnxOfflineRecognizerResult *r);
]]

local lib            -- sherpa c-api handle
local recognizer     -- lazy cache (cdata, KHÔNG nil-check qua `if recognizer`)
local load_err       -- lỗi load lây (fail 1 lần → nhớ)
local sizeof_logged = false

local function file_exists(path)
    local f = io.open(path, "rb")
    if f then f:close() return true end
    return false
end

--- Model đầy đủ chưa (dùng trước khi ghi âm để fail sớm, không phải lúc decode).
function M.available()
    return file_exists(ASR_DIR .. "encoder.int8.onnx")
        and file_exists(ASR_DIR .. "decoder.onnx")
        and file_exists(ASR_DIR .. "joiner.int8.onnx")
        and file_exists(ASR_DIR .. "tokens.txt")
end

--- Load lib + version/sizeof guard. Trả true hoặc nil, err (lỗi lây).
local function ensure_lib()
    if lib then return true end
    if load_err then return nil, load_err end
    local ok, res = pcall(function()
        ffi.cdef(CDEF)
        local L = ffi.load("libsherpa-onnx-c-api.so")
        local ver = ffi.string(L.SherpaOnnxGetVersionStr())
        if ver ~= EXPECTED_VERSION then
            error("sherpa version " .. ver .. " ~= " .. EXPECTED_VERSION)
        end
        local sz = ffi.sizeof("SherpaOnnxOfflineRecognizerConfig")
        if sz ~= EXPECTED_SIZEOF then
            error("sizeof(RecognizerConfig) " .. tostring(sz) .. " ~= " .. EXPECTED_SIZEOF)
        end
        if not sizeof_logged then
            logger.info("voiceinput asr: sherpa " .. ver .. " sizeof=" .. sz)
            sizeof_logged = true
        end
        return L
    end)
    if not ok then
        load_err = "asr_load: " .. tostring(res)
        logger.warn("voiceinput:", load_err)
        return nil, load_err
    end
    lib = res
    return true
end

--- Tạo recognizer (lazy, cache). Trả true hoặc nil, err.
function M.ensure()
    if recognizer then return true end
    local ok, err = ensure_lib()
    if not ok then return nil, err end
    if not M.available() then return nil, "missing_model:" .. ASR_DIR end
    local ok2, res = pcall(function()
        -- GIỮ refs string sống trong suốt call (LuaJIT KHÔNG auto-anchor
        -- string gán vào const char* field).
        local paths = {
            encoder = ASR_DIR .. "encoder.int8.onnx",
            decoder = ASR_DIR .. "decoder.onnx",
            joiner  = ASR_DIR .. "joiner.int8.onnx",
            tokens  = ASR_DIR .. "tokens.txt",
            provider = "cpu",
            decoding = "greedy_search",
        }
        local cfg = ffi.new("SherpaOnnxOfflineRecognizerConfig")
        cfg.feat_config.sample_rate = 16000
        cfg.feat_config.feature_dim = 80
        cfg.model_config.transducer.encoder = paths.encoder
        cfg.model_config.transducer.decoder = paths.decoder
        cfg.model_config.transducer.joiner = paths.joiner
        cfg.model_config.tokens = paths.tokens
        cfg.model_config.num_threads = 2
        cfg.model_config.debug = 0
        cfg.model_config.provider = paths.provider
        cfg.decoding_method = paths.decoding
        cfg.max_active_paths = 4
        local r = lib.SherpaOnnxCreateOfflineRecognizer(cfg)
        if r == nil or r == ffi.cast("void*", 0) then
            error("CreateOfflineRecognizer returned NULL")
        end
        paths = nil -- sau call: sherpa đã đọc file xong, string không cần giữ
        return r
    end)
    if not ok2 then
        load_err = "asr_create: " .. tostring(res)
        logger.warn("voiceinput:", load_err)
        return nil, load_err
    end
    recognizer = res
    logger.info("voiceinput asr: recognizer ready")
    return true
end

--- Nhận dạng 1 utterance.
-- @param samples cdata int16_t[?] (mẫu PCM 16k mono)
-- @param n số mẫu (>0)
-- @return text (string, có thể "") hoặc nil, err
function M.decode(samples, n)
    if not samples or not n or n < 1600 then -- <0.1s → quá ngắn, không decode
        return nil, "too_short"
    end
    local ok, err = M.ensure()
    if not ok then return nil, err end

    -- int16 → float [-1,1] (AcceptWaveformOffline nhận float*)
    local floats = ffi.new("float[?]", n)
    for i = 0, n - 1 do
        floats[i] = samples[i] / 32768
    end

    local ok2, res = pcall(function()
        local stream = lib.SherpaOnnxCreateOfflineStream(recognizer)
        if stream == nil then error("CreateOfflineStream NULL") end
        lib.SherpaOnnxAcceptWaveformOffline(stream, 16000, floats, n)
        lib.SherpaOnnxDecodeOfflineStream(recognizer, stream)
        local r = lib.SherpaOnnxGetOfflineStreamResult(stream)
        local text = ""
        if r ~= nil then
            if r.text ~= nil then text = ffi.string(r.text) end
            lib.SherpaOnnxDestroyOfflineRecognizerResult(r)
        end
        lib.SherpaOnnxDestroyOfflineStream(stream)
        return text
    end)
    if not ok2 then
        logger.warn("voiceinput: decode error", tostring(res))
        return nil, "decode: " .. tostring(res)
    end
    -- trim
    return (res:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Giải phóng recognizer (gọi khi đóng plugin/document — model ~30MB RAM).
function M.close()
    if recognizer and lib then
        pcall(function() lib.SherpaOnnxDestroyOfflineRecognizer(recognizer) end)
    end
    recognizer = nil
end

-- export cho verify
M._ASR_DIR = ASR_DIR
M._EXPECTED_VERSION = EXPECTED_VERSION
M._EXPECTED_SIZEOF = EXPECTED_SIZEOF
M._ensure_lib = ensure_lib

return M
