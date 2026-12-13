#import "../Llama/LlamaBridge.h"   // 旧实现（LegacyLlamaBridge），显式路径避免与 Runner 新桥接混淆
#import "llama.h"
#include <cstring>
#include <cstdarg>
#include <vector>
#include <string>
#include <cmath>
#include <sys/stat.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

@interface LegacyLlamaBridge () {
    struct llama_model * _model;
    struct llama_context * _ctx;
    struct llama_sampler * _sampler;
    const struct llama_vocab * _vocab;
    NSString * _lastDiagnostics;
    NSString * _modelPath;
}
@end

@implementation LegacyLlamaBridge

- (instancetype)init {
    if (self = [super init]) {
        _model = nullptr; _ctx = nullptr; _sampler = nullptr; _vocab = nullptr;
        _lastDiagnostics = @""; _modelPath = @"";
        llama_backend_init();
    }
    return self;
}

- (BOOL)isLoaded { return _model != nullptr && _ctx != nullptr; }
- (NSString *)lastDiagnostics { return _lastDiagnostics ?: @""; }

static NSError *LlamaErr(NSString *msg) {
    return [NSError errorWithDomain:@"LlamaBridge" code:1
                           userInfo:@{NSLocalizedDescriptionKey: msg}];
}

- (void)log:(NSMutableString *)diag fmt:(NSString *)fmt, ... {
    va_list args;
    va_start(args, fmt);
    NSString *line = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    [diag appendString:line];
    [diag appendString:@"\n"];
    NSLog(@"[LLAMA] %@", line);
}

/// GGUF 元信息（model.meta.*），全部打印到日志。
- (void)dumpModelMeta:(NSMutableString *)diag {
    int32_t count = llama_model_meta_count(_model);
    [self log:diag fmt:@"GGUF meta count=%d", count];
    for (int32_t i = 0; i < count && i < 40; i++) {
        char key[512] = {0}, val[512] = {0};
        if (llama_model_meta_key_by_index(_model, i, key, sizeof(key)) > 0 &&
            llama_model_meta_val_str(_model, key, val, sizeof(val)) > 0) {
            // 只打印关键 meta，避免日志过长
            NSString *k = [NSString stringWithUTF8String:key];
            if ([k containsString:@"chat_template"] || [k containsString:@"tokenizer"] ||
                [k containsString:@"context"] || [k containsString:@"architectures"] ||
                [k hasPrefix:@"general."]) {
                NSString *v = [NSString stringWithUTF8String:val];
                if (v.length > 120) v = [[v substringToIndex:120] stringByAppendingString:@"..."];
                [self log:diag fmt:@"  meta[%d] %@ = %@", i, k, v];
            }
        }
    }
}

- (BOOL)loadModelAtPath:(NSString *)path
          contextLength:(int32_t)contextLength
              gpuLayers:(int32_t)gpuLayers
                  error:(NSError **)error {
    [self unload];
    NSMutableString *diag = [NSMutableString string];
    [self log:diag fmt:@"=== loadModel ==="];
    [self log:diag fmt:@"path=%@", path];
    struct stat st; off_t fileSize = 0;
    if (stat([path fileSystemRepresentation], &st) == 0) fileSize = st.st_size;
    [self log:diag fmt:@"fileSize=%lld bytes (%.1f MB)", (long long)fileSize, fileSize/1024.0/1024.0];

    struct llama_model_params mparams; memset(&mparams, 0, sizeof(mparams));
    mparams.n_gpu_layers = gpuLayers;
    _model = llama_model_load_from_file([path fileSystemRepresentation], mparams);
    if (!_model) {
        [self log:diag fmt:@"load FAILED: NULL"];
        _lastDiagnostics = diag;
        if (error) *error = LlamaErr(@"模型加载失败"); return NO;
    }
    _vocab = llama_model_get_vocab(_model);
    _modelPath = path;
    [self log:diag fmt:@"model loaded OK, n_vocab=%d bos=%d eos=%d",
        llama_vocab_n_tokens(_vocab), llama_vocab_bos(_vocab), llama_vocab_eos(_vocab)];
    char desc[256] = {0}; llama_model_desc(_model, desc, sizeof(desc));
    [self log:diag fmt:@"modelDesc=%s", desc];
    [self dumpModelMeta:diag];

    struct llama_context_params cparams; memset(&cparams, 0, sizeof(cparams));
    cparams.n_ctx = (uint32_t)contextLength;
    cparams.n_batch = 512;
    cparams.n_threads = 4;
    cparams.n_threads_batch = 4;
    cparams.offload_kqv = gpuLayers > 0;
    _ctx = llama_init_from_model(_model, cparams);
    if (!_ctx) {
        [self log:diag fmt:@"context FAILED"];
        _lastDiagnostics = diag;
        llama_model_free(_model); _model = nullptr; _vocab = nullptr;
        if (error) *error = LlamaErr(@"上下文创建失败"); return NO;
    }
    [self log:diag fmt:@"context OK, n_ctx=%u", llama_n_ctx(_ctx)];
    const char *tmpl = llama_model_chat_template(_model, nullptr);
    [self log:diag fmt:@"chatTemplate=%@", tmpl ? [NSString stringWithUTF8String:tmpl] : @"(NULL)"];
    _lastDiagnostics = diag;
    return YES;
}

- (nullable NSString *)chatTemplate {
    if (!_model) return nil;
    const char *tmpl = llama_model_chat_template(_model, nullptr);
    return tmpl ? [NSString stringWithUTF8String:tmpl] : nil;
}
- (nullable NSString *)modelDescription {
    if (!_model) return nil;
    char buf[256] = {0}; llama_model_desc(_model, buf, sizeof(buf));
    return [NSString stringWithUTF8String:buf];
}

/// 手动构造 batch（token/pos/n_seq_id/seq_id/logits 全部明确设置）。
static struct llama_batch makeBatch(const std::vector<llama_token> &tokens, int32_t startPos, bool logitsLast) {
    struct llama_batch batch; memset(&batch, 0, sizeof(batch));
    int32_t n = (int32_t)tokens.size();
    batch.n_tokens = n;
    batch.token = const_cast<llama_token *>(tokens.data());
    static std::vector<llama_pos> posBuf;
    static std::vector<int32_t> nseqBuf;
    static std::vector<llama_seq_id> seqValBuf;
    static std::vector<llama_seq_id *> seqPtrBuf;
    static std::vector<int8_t> logitBuf;
    posBuf.resize(n);
    for (int32_t i = 0; i < n; i++) posBuf[i] = startPos + i;
    nseqBuf.assign(n, 1);
    seqValBuf.assign(n, 0);
    seqPtrBuf.resize(n);
    for (int32_t i = 0; i < n; i++) seqPtrBuf[i] = &seqValBuf[i];
    logitBuf.assign(n, 0);
    if (logitsLast && n > 0) logitBuf[n-1] = 1;
    batch.pos = posBuf.data();
    batch.n_seq_id = nseqBuf.data();
    batch.seq_id = seqPtrBuf.data();
    batch.logits = logitBuf.data();
    return batch;
}

/// 打印 token id 列表 + detokenize 回文本（验证特殊标记是否被识别）。
- (void)logTokens:(NSMutableString *)diag tokens:(const std::vector<llama_token> &)tokens {
    NSMutableString *ids = [NSMutableString string];
    for (size_t i = 0; i < tokens.size(); i++) {
        [ids appendFormat:@"%d ", tokens[i]];
        if (i > 0 && i % 20 == 0) [ids appendString:@"\n    "];
    }
    [self log:diag fmt:@"PROMPT TOKEN IDS (%zu):\n    %@", tokens.size(), ids];
    std::vector<char> buf(tokens.size() * 8 + 64, 0);
    int32_t dn = llama_detokenize(_vocab, tokens.data(), (int32_t)tokens.size(), buf.data(), (int32_t)buf.size(), true, true);
    NSString *roundtrip = dn > 0 ? [[NSString alloc] initWithBytes:buf.data() length:dn encoding:NSUTF8StringEncoding] : @"(fail)";
    [self log:diag fmt:@"DETOKENIZE ROUNDTRIP:\n%@", roundtrip];
    // 检查特殊标记 token id
    [self log:diag fmt:@"special check: im_start tokenize roundtrip above; bos=%d eos=%d", llama_vocab_bos(_vocab), llama_vocab_eos(_vocab)];
}

/// 核心生成：corePrompt 是已经组装好的完整 prompt 字符串（不再内部套模板）。
- (nullable NSString *)generateCore:(NSString *)finalPrompt
                          maxTokens:(int32_t)maxTokens
                        temperature:(float)temperature
                                topP:(float)topP
                    repetitionPenalty:(float)repetitionPenalty
                            onToken:(void (^)(NSString *))onToken
                        cancelCheck:(BOOL (^)(void))cancelCheck
                              error:(NSError **)error {
    NSMutableString *diag = [NSMutableString string];
    [self log:diag fmt:@"params: maxTokens=%d temperature=%.3f topP=%.3f repPen=%.3f n_ctx=%u",
        maxTokens, temperature, topP, repetitionPenalty, _ctx ? llama_n_ctx(_ctx) : 0];

    // 0) 每次生成前清空 KV cache（关键：避免旧缓存污染）
    llama_memory_t mem = llama_get_memory(_ctx);
    if (mem) { llama_memory_clear(mem, true); [self log:diag fmt:@"KV cache CLEARED before generate"]; }

    [self log:diag fmt:@"FINAL PROMPT:\n%@", finalPrompt];
    std::string p([finalPrompt UTF8String]);

    // 1) tokenize（负数取绝对值）
    int32_t ntok = llama_tokenize(_vocab, p.data(), (int32_t)p.size(), nullptr, 0, true, true);
    if (ntok < 0) ntok = -ntok;
    [self log:diag fmt:@"tokenize ntok=%d", ntok];
    if (ntok <= 0 || ntok >= (int32_t)llama_n_ctx(_ctx)) {
        _lastDiagnostics = diag;
        if (error) *error = LlamaErr(ntok <= 0 ? @"tokenize 返回 0" : @"上下文溢出");
        return nil;
    }
    std::vector<llama_token> tokens(ntok);
    int32_t realN = llama_tokenize(_vocab, p.data(), (int32_t)p.size(), tokens.data(), ntok, true, true);
    if (realN < 0) realN = -realN;
    if (realN > 0 && realN <= ntok) tokens.resize(realN);
    [self log:diag fmt:@"tokenize realN=%zu", tokens.size()];
    [self logTokens:diag tokens:tokens];

    // 2) sampler chain —— 调试版：只用 greedy，排除采样器干扰。
    // 如果 greedy 也乱码，100% 是 forward/KV cache/batch 问题，与采样无关。
    struct llama_sampler_chain_params sparams = llama_sampler_chain_default_params();
    struct llama_sampler *sampler = llama_sampler_chain_init(sparams);
    llama_sampler_chain_add(sampler, llama_sampler_init_greedy());
    [self log:diag fmt:@"sampler = GREEDY ONLY (debug)"];

    // 3) prompt decode —— 用官方 llama_batch_get_one，pos 由 llama_decode 自动跟踪。
    // 关键：必须一次性喂入全部 prompt token，logits 才对应最后一个 token。
    {
        struct llama_batch batch = llama_batch_get_one(tokens.data(), (int32_t)tokens.size());
        int32_t dec = llama_decode(_ctx, batch);
        [self log:diag fmt:@"decode prompt (batch_get_one) n=%zu -> %d", tokens.size(), dec];
        if (dec < 0) { llama_sampler_free(sampler); _lastDiagnostics = diag;
            if (error) *error = LlamaErr([NSString stringWithFormat:@"prompt decode 失败 %d", dec]); return nil; }
    }

    // 4) 生成循环：累积 token，最后统一 detokenize（修 UTF-8 乱码）
    // 关键：llama_sampler_sample() 内部已经调用了 llama_sampler_accept()，
    // 千万不要再手动 accept —— 重复 accept 会破坏 penalties/dist 采样器状态，
    // 导致重复字（"等等等"）和乱码数字。
    std::vector<llama_token> generated;
    int bos = llama_vocab_bos(_vocab), eos = llama_vocab_eos(_vocab);
    for (int i = 0; i < maxTokens; i++) {
        if (cancelCheck && cancelCheck()) { [self log:diag fmt:@"取消 at i=%d", i]; break; }

        // ===== 诊断：全量重算模式 =====
        // 每步清空 KV cache，把 prompt + 所有已生成 token 一次性完整 forward。
        // 不依赖增量 KV cache / llama_batch_get_one 的自动 pos 跟踪。
        // 若这样输出通顺 => 确认是增量缓存 bug；若仍乱码 => 库/权重问题。
        llama_memory_clear(llama_get_memory(_ctx), true);
        std::vector<llama_token> full = tokens;
        full.insert(full.end(), generated.begin(), generated.end());
        if ((int32_t)full.size() > (int32_t)llama_n_ctx(_ctx)) {
            [self log:diag fmt:@"上下文溢出：full=%zu > n_ctx=%u", full.size(), llama_n_ctx(_ctx)]; break;
        }
        struct llama_batch fbatch = llama_batch_get_one(full.data(), (int32_t)full.size());
        int32_t fdec = llama_decode(_ctx, fbatch);
        llama_synchronize(_ctx);
        if (i < 3) [self log:diag fmt:@"FULL decode i=%d n=%zu -> %d", i, full.size(), fdec];
        if (fdec < 0) { [self log:diag fmt:@"FULL decode FAILED at i=%d", i]; break; }

        // 采样前打印 top5 logits 诊断——确认 forward 输出是否正常
        if (i < 5) {
            const float *logits = llama_get_logits_ith(_ctx, -1);
            if (logits) {
                int nv = llama_vocab_n_tokens(_vocab);
                // 找 top5
                struct { float v; int id; } top[5] = {{-1e30f,-1},{-1e30f,-1},{-1e30f,-1},{-1e30f,-1},{-1e30f,-1}};
                bool hasNaN = false;
                for (int v = 0; v < nv; v++) {
                    float x = logits[v];
                    if (std::isnan(x)) { hasNaN = true; continue; }
                    for (int k = 0; k < 5; k++) {
                        if (x > top[k].v) {
                            for (int m = 4; m > k; m--) top[m] = top[m-1];
                            top[k] = {x, v}; break;
                        }
                    }
                }
                NSMutableString *t5 = [NSMutableString string];
                for (int k = 0; k < 5; k++) {
                    char b[64]={0}; int bn=llama_token_to_piece(_vocab, top[k].id, b, sizeof(b), 0, false);
                    NSString *t=bn>0?[[NSString alloc] initWithBytes:b length:bn encoding:NSUTF8StringEncoding]:@"";
                    if(t.length>12) t=[t substringToIndex:12];
                    [t5 appendFormat:@"[%d:%.2f '%@'] ", top[k].id, top[k].v, t];
                }
                [self log:diag fmt:@"logits[%d] top5: %@ NaN=%d", i, t5, hasNaN];
            } else {
                [self log:diag fmt:@"logits[%d]: NULL", i];
            }
        }

        llama_token id = llama_sampler_sample(sampler, _ctx, -1);  // 内部已 accept

        char piece[256] = {0};
        int32_t pn = llama_token_to_piece(_vocab, id, piece, sizeof(piece), 0, false);
        NSString *ptxt = pn > 0 ? [[NSString alloc] initWithBytes:piece length:pn encoding:NSUTF8StringEncoding] : @"";
        if (i < 20) {
            [self log:diag fmt:@"sample[%d] id=%d text=%@ BOS=%d EOS=%d",
                i, id, ptxt.length>20?[ptxt substringToIndex:20]:ptxt, (id==bos), (id==eos)];
        }
        if (id < 0 || id == eos) { [self log:diag fmt:@"stop: id<0 or EOS at i=%d", i]; break; }
        if (id == bos && i == 0) { [self log:diag fmt:@"WARN: 第一个 token 是 BOS（可能重复插入）"]; }

        generated.push_back(id);
        // 不再手动 llama_sampler_accept —— sample 内部已做。

        // 流式：对本 token 直接 to_piece special=false
        if (pn > 0 && ptxt && onToken) onToken(ptxt);

        // 全量重算模式下，这里不再做增量 decode（下一步循环开头会整体重算）。
    }

    // 5) 统一 detokenize 得到干净文本
    std::vector<char> outBuf(generated.size()*8 + 256, 0);
    int32_t dn = llama_detokenize(_vocab, generated.data(), (int32_t)generated.size(), outBuf.data(), (int32_t)outBuf.size(), true, false);
    NSString *finalText = dn > 0 ? [[NSString alloc] initWithBytes:outBuf.data() length:dn encoding:NSUTF8StringEncoding] : @"";
    [self log:diag fmt:@"生成结束: tokens=%zu detokenizeLen=%d", generated.size(), dn];
    [self log:diag fmt:@"FINAL OUTPUT:\n%@", finalText ?: @"(nil)"];

    llama_sampler_free(sampler);
    _lastDiagnostics = diag;
    if (generated.empty()) { if (error) *error = LlamaErr(@"生成 0 token"); return nil; }
    return finalText.length > 0 ? finalText : @"";
}

/// 模板路径：用 chat template 组装 prompt。
- (nullable NSString *)generateWithPrompt:(NSString *)prompt
                                 maxTokens:(int32_t)maxTokens
                               temperature:(float)temperature
                                       topP:(float)topP
                           repetitionPenalty:(float)repetitionPenalty
                                   onToken:(void (^)(NSString *))onToken
                               cancelCheck:(BOOL (^)(void))cancelCheck
                                     error:(NSError **)error {
    if (![self isLoaded]) { if (error) *error = LlamaErr(@"模型未加载"); return nil; }
    const char *tmpl = llama_model_chat_template(_model, nullptr);
    if (!tmpl) { if (error) *error = LlamaErr(@"模型没有 chat template"); return nil; }
    llama_chat_message chat[1];
    chat[0].role = "user"; chat[0].content = [prompt UTF8String];
    int32_t need = llama_chat_apply_template(tmpl, chat, 1, true, nullptr, 0);
    std::string finalPrompt;
    if (need > 0) {
        std::vector<char> formatted(need+1, 0);
        int32_t written = llama_chat_apply_template(tmpl, chat, 1, true, formatted.data(), need+1);
        if (written > 0) finalPrompt.assign(formatted.data(), written);
    }
    if (finalPrompt.empty()) {
        finalPrompt = "<|im_start|>system\nYou are a helpful assistant.<|im_end|>\n<|im_start|>user\n"
                    + std::string([prompt UTF8String]) + "<|im_end|>\n<|im_start|>assistant\n";
    }
    NSString *nsPrompt = [NSString stringWithUTF8String:finalPrompt.c_str()];
    return [self generateCore:nsPrompt maxTokens:maxTokens temperature:temperature
                         topP:topP repetitionPenalty:repetitionPenalty
                     onToken:onToken cancelCheck:cancelCheck error:error];
}

/// 硬编码 Qwen prompt 路径（绕过模板，用于区分模板 bug）。
- (nullable NSString *)generateHardcodedPrompt:(int32_t)maxTokens
                              temperature:(float)temperature
                                      topP:(float)topP
                          repetitionPenalty:(float)repetitionPenalty
                                  onToken:(void (^)(NSString *))onToken
                              cancelCheck:(BOOL (^)(void))cancelCheck
                                    error:(NSError **)error {
    if (![self isLoaded]) { if (error) *error = LlamaErr(@"模型未加载"); return nil; }
    NSString *hard = @"<|im_start|>system\nYou are a helpful assistant.<|im_end|>\n<|im_start|>user\n你好，请用一句话介绍自己。<|im_end|>\n<|im_start|>assistant\n";
    return [self generateCore:hard maxTokens:maxTokens temperature:temperature
                         topP:topP repetitionPenalty:repetitionPenalty
                     onToken:onToken cancelCheck:cancelCheck error:error];
}

- (void)unload {
    if (_sampler) { llama_sampler_free(_sampler); _sampler = nullptr; }
    if (_ctx) { llama_free(_ctx); _ctx = nullptr; }
    if (_model) { llama_model_free(_model); _model = nullptr; }
    _vocab = nullptr;
}
- (void)dealloc { [self unload]; }

@end

#pragma clang diagnostic pop
