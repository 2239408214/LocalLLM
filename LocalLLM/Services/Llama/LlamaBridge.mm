#import "LlamaBridge.h"
#import "llama.h"
#include <cstring>
#include <cstdarg>
#include <vector>
#include <string>
#include <sys/stat.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

@interface LlamaBridge () {
    struct llama_model * _model;
    struct llama_context * _ctx;
    struct llama_sampler * _sampler;
    const struct llama_vocab * _vocab;
    NSString * _lastDiagnostics;
    NSString * _modelPath;
}
@end

@implementation LlamaBridge

- (instancetype)init {
    if (self = [super init]) {
        _model = nullptr; _ctx = nullptr; _sampler = nullptr; _vocab = nullptr;
        _lastDiagnostics = @"";
        _modelPath = @"";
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

- (BOOL)loadModelAtPath:(NSString *)path
          contextLength:(int32_t)contextLength
              gpuLayers:(int32_t)gpuLayers
                  error:(NSError **)error {
    [self unload];
    NSMutableString *diag = [NSMutableString string];
    [self log:diag fmt:@"=== loadModel ==="];
    [self log:diag fmt:@"path=%@", path];

    struct stat st;
    off_t fileSize = 0;
    if (stat([path fileSystemRepresentation], &st) == 0) fileSize = st.st_size;
    [self log:diag fmt:@"fileSize=%lld bytes (%.1f MB)", (long long)fileSize, fileSize/1024.0/1024.0];

    struct llama_model_params mparams;
    memset(&mparams, 0, sizeof(mparams));
    mparams.n_gpu_layers = gpuLayers;

    _model = llama_model_load_from_file([path fileSystemRepresentation], mparams);
    if (!_model) {
        [self log:diag fmt:@"load FAILED: llama_model_load_from_file returned NULL"];
        _lastDiagnostics = diag;
        if (error) *error = LlamaErr(@"模型加载失败：llama_model_load_from_file 返回 NULL（文件损坏或内存不足）");
        return NO;
    }
    _vocab = llama_model_get_vocab(_model);
    _modelPath = path;
    [self log:diag fmt:@"model loaded OK, vocab=%p, n_vocab=%d", (void*)_vocab, llama_vocab_n_tokens(_vocab)];

    struct llama_context_params cparams;
    memset(&cparams, 0, sizeof(cparams));
    cparams.n_ctx = (uint32_t)contextLength;
    cparams.n_batch = 512;
    cparams.n_threads = 4;
    cparams.n_threads_batch = 4;
    cparams.offload_kqv = gpuLayers > 0;

    _ctx = llama_init_from_model(_model, cparams);
    if (!_ctx) {
        [self log:diag fmt:@"context FAILED: llama_init_from_model returned NULL"];
        _lastDiagnostics = diag;
        llama_model_free(_model); _model = nullptr; _vocab = nullptr;
        if (error) *error = LlamaErr(@"上下文创建失败：llama_init_from_model 返回 NULL（contextLength 过大？）");
        return NO;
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
    char buf[256] = {0};
    llama_model_desc(_model, buf, sizeof(buf));
    return [NSString stringWithUTF8String:buf];
}

/// 手动构造 llama_batch（明确设置 token/pos/n_seq_id/logits），避免 llama_batch_get_one 的 logits 问题。
static struct llama_batch makeBatch(const std::vector<llama_token> &tokens, int32_t startPos, bool logitsLast) {
    struct llama_batch batch;
    memset(&batch, 0, sizeof(batch));
    int32_t n = (int32_t)tokens.size();
    batch.n_tokens = n;
    batch.token = const_cast<llama_token *>(tokens.data());
    // pos / n_seq_id / seq_id / logits 需要可写数组，用静态缓冲（batch 在 decode 同步使用）
    static std::vector<llama_pos> posBuf;
    static std::vector<int32_t> nseqBuf;
    static std::vector<llama_seq_id> seqValBuf;   // 每个 token 的 seq id 值
    static std::vector<llama_seq_id *> seqPtrBuf; // 每个 token 指向 seqValBuf 的指针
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

- (nullable NSString *)generateWithPrompt:(NSString *)prompt
                                 maxTokens:(int32_t)maxTokens
                               temperature:(float)temperature
                                       topP:(float)topP
                                   onToken:(void (^)(NSString *))onToken
                               cancelCheck:(BOOL (^)(void))cancelCheck
                                     error:(NSError **)error {
    NSMutableString *diag = [NSMutableString string];
    [self log:diag fmt:@"=== generate start ==="];
    [self log:diag fmt:@"modelPath=%@", _modelPath];
    [self log:diag fmt:@"params: maxTokens=%d temperature=%.3f topP=%.3f n_ctx=%u",
        maxTokens, temperature, topP, _ctx ? llama_n_ctx(_ctx) : 0];

    if (![self isLoaded]) {
        [self log:diag fmt:@"ERROR: 模型未加载"];
        _lastDiagnostics = diag;
        if (error) *error = LlamaErr(@"模型未加载"); return nil;
    }
    if (maxTokens <= 0) {
        [self log:diag fmt:@"ERROR: maxTokens<=0"];
        _lastDiagnostics = diag;
        if (error) *error = LlamaErr(@"maxTokens 为 0，无法生成"); return nil;
    }

    // 1) 读取 chat template
    const char *tmpl = llama_model_chat_template(_model, nullptr);
    if (!tmpl) {
        [self log:diag fmt:@"ERROR: 模型没有 chat template"];
        _lastDiagnostics = diag;
        if (error) *error = LlamaErr(@"模型没有 chat template，无法格式化对话"); return nil;
    }
    NSString *tmplStr = [NSString stringWithUTF8String:tmpl];
    [self log:diag fmt:@"chatTemplate=%@", tmplStr];

    // 2) 用模板格式化
    llama_chat_message chat[1];
    chat[0].role = "user";
    chat[0].content = [prompt UTF8String];
    int32_t need = llama_chat_apply_template(tmpl, chat, 1, true, nullptr, 0);
    [self log:diag fmt:@"apply_template need=%d", need];
    std::string finalPrompt;
    if (need > 0) {
        std::vector<char> formatted(need + 1, 0);
        int32_t written = llama_chat_apply_template(tmpl, chat, 1, true, formatted.data(), need + 1);
        [self log:diag fmt:@"apply_template written=%d", written];
        if (written > 0) finalPrompt.assign(formatted.data(), written);
    }
    // 3) 模板失败回退手动 Qwen2.5 格式
    if (finalPrompt.empty()) {
        [self log:diag fmt:@"模板格式化失败，回退手动 Qwen prompt"];
        finalPrompt = "<|im_start|>system\nYou are a helpful assistant.<|im_end|>\n<|im_start|>user\n"
                      + std::string([prompt UTF8String])
                      + "<|im_end|>\n<|im_start|>assistant\n";
    }
    [self log:diag fmt:@"FINAL PROMPT:\n%@", [NSString stringWithUTF8String:finalPrompt.c_str()]];

    // 4) tokenize
    // 注意 llama.cpp 约定：tokens=NULL, n_tokens_max=0 查询时，若 buffer 不足会返回
    // 负值（-需要的 token 数）。所以 -9 表示需要 9 个 token，是正常结果，必须取绝对值。
    int32_t ntok = llama_tokenize(_vocab, finalPrompt.data(), (int32_t)finalPrompt.size(), nullptr, 0, true, true);
    [self log:diag fmt:@"tokenize query raw=%d", ntok];
    if (ntok < 0) ntok = -ntok;
    [self log:diag fmt:@"tokenize ntok(absolute)=%d", ntok];
    if (ntok <= 0) {
        [self log:diag fmt:@"ERROR: tokenize 返回 0 token"];
        _lastDiagnostics = diag;
        if (error) *error = LlamaErr(@"tokenize 失败，返回 0 token"); return nil;
    }
    if (ntok >= (int32_t)llama_n_ctx(_ctx)) {
        [self log:diag fmt:@"ERROR: prompt token 数 %d 超过 context %u", ntok, llama_n_ctx(_ctx)];
        _lastDiagnostics = diag;
        if (error) *error = LlamaErr(@"上下文溢出：prompt token 数超过 contextLength"); return nil;
    }
    std::vector<llama_token> tokens(ntok);
    int32_t realN = llama_tokenize(_vocab, finalPrompt.data(), (int32_t)finalPrompt.size(), tokens.data(), ntok, true, true);
    if (realN < 0) realN = -realN;
    if (realN > 0 && realN < ntok) ntok = realN; // 用真实写入数量
    [self log:diag fmt:@"tokenize realN=%d, 使用 ntok=%d", realN, ntok];

    // 5) sampler chain
    struct llama_sampler_chain_params sparams = llama_sampler_chain_default_params();
    struct llama_sampler *sampler = llama_sampler_chain_init(sparams);
    llama_sampler_chain_add(sampler, llama_sampler_init_top_p(topP, 1));
    llama_sampler_chain_add(sampler, llama_sampler_init_temp(temperature));
    llama_sampler_chain_add(sampler, llama_sampler_init_dist(1234));

    // 6) prompt decode：一次性喂入全部 token（logits 只在最后一个为 true）
    int32_t pos = 0;
    int32_t batchSize = 512;
    for (int32_t i = 0; i < ntok; i += batchSize) {
        int32_t count = std::min(batchSize, ntok - i);
        std::vector<llama_token> chunk(tokens.begin() + i, tokens.begin() + i + count);
        bool isLast = (i + count >= ntok);
        struct llama_batch batch = makeBatch(chunk, pos, isLast);
        int32_t dec = llama_decode(_ctx, batch);
        [self log:diag fmt:@"decode chunk i=%d count=%d isLast=%d pos=%d -> %d", i, count, isLast, pos, dec];
        if (dec < 0) {
            llama_sampler_free(sampler);
            [self log:diag fmt:@"ERROR: llama_decode 失败"];
            _lastDiagnostics = diag;
            if (error) *error = LlamaErr([NSString stringWithFormat:@"prompt decode 失败（返回值 %d）", dec]);
            return nil;
        }
        pos += count;
    }

    // 7) 生成循环
    NSMutableString *output = [NSMutableString string];
    int produced = 0;
    for (int i = 0; i < maxTokens; i++) {
        if (cancelCheck && cancelCheck()) {
            [self log:diag fmt:@"生成被取消 at i=%d，已产生 %d token", i, produced];
            break;
        }
        llama_token id = llama_sampler_sample(sampler, _ctx, -1);
        if (i == 0) {
            char firstBuf[128] = {0};
            int32_t fn = llama_token_to_piece(_vocab, id, firstBuf, sizeof(firstBuf), 0, true);
            NSString *firstText = fn > 0 ? [[NSString alloc] initWithBytes:firstBuf length:fn encoding:NSUTF8StringEncoding] : @"(none)";
            [self log:diag fmt:@"first sampled token id=%d text=%@ isEOS=%d", id, firstText, llama_vocab_is_eog(_vocab, id)];
        }
        if (id < 0) {
            [self log:diag fmt:@"ERROR: 采样返回负 id=%d", id];
            break;
        }
        if (llama_vocab_is_eog(_vocab, id)) {
            [self log:diag fmt:@"第一个/当前 token 是 EOS at i=%d", i];
            break;
        }

        char piece[128] = {0};
        int32_t n = llama_token_to_piece(_vocab, id, piece, sizeof(piece), 0, true);
        if (n > 0) {
            NSString *s = [[NSString alloc] initWithBytes:piece length:n encoding:NSUTF8StringEncoding];
            if (s) { [output appendString:s]; produced++; if (onToken) onToken(s); }
        } else {
            [self log:diag fmt:@"token_to_piece 返回 %d for id=%d", n, id];
        }
        llama_sampler_accept(sampler, id);

        std::vector<llama_token> next = { id };
        struct llama_batch nb = makeBatch(next, pos, true);
        int32_t dec = llama_decode(_ctx, nb);
        if (i < 2) [self log:diag fmt:@"decode gen i=%d -> %d", i, dec];
        if (dec < 0) { [self log:diag fmt:@"ERROR: 生成 decode 失败 at i=%d", i]; break; }
        pos++;
        if (pos >= (int32_t)llama_n_ctx(_ctx)) {
            [self log:diag fmt:@"上下文溢出 at i=%d pos=%d", i, pos];
            break;
        }
    }

    [self log:diag fmt:@"生成结束：produced=%d tokens, outputLen=%lu", produced, (unsigned long)output.length];
    // 具体失败原因分类，写进 error
    if (produced == 0) {
        if (cancelCheck && cancelCheck()) {
            [self log:diag fmt:@"分类：生成被取消，0 token"];
            _lastDiagnostics = diag;
            if (error) *error = LlamaErr(@"生成被取消，未产生输出");
        } else {
            [self log:diag fmt:@"分类：生成 0 token（首 token EOS 或采样失败）"];
            _lastDiagnostics = diag;
            if (error) *error = LlamaErr(@"生成 0 个 token：首个采样 token 是 EOS 或采样失败，请看诊断日志");
        }
        llama_sampler_free(sampler);
        return nil;
    }

    llama_sampler_free(sampler);
    _lastDiagnostics = diag;
    return output;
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
