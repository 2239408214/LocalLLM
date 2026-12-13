#import "LlamaBridge.h"
#import "llama.h"
#include <cstring>
#include <vector>

// llama.cpp commit 196ccf48：decode/batch_get_one 标记 DEPRECATED 但仍可用，
// 这里用经典解码循环（稳定）+ 新 sampler chain，局部关闭弃用警告。
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

@interface LlamaBridge () {
    struct llama_model * _model;
    struct llama_context * _ctx;
    struct llama_sampler * _sampler;
    const struct llama_vocab * _vocab;
}
@end

@implementation LlamaBridge

- (instancetype)init {
    if (self = [super init]) {
        _model = nullptr; _ctx = nullptr; _sampler = nullptr; _vocab = nullptr;
        llama_backend_init();
    }
    return self;
}

- (BOOL)isLoaded { return _model != nullptr && _ctx != nullptr; }

static NSError *LlamaErr(NSString *msg) {
    return [NSError errorWithDomain:@"LlamaBridge" code:1
                           userInfo:@{NSLocalizedDescriptionKey: msg}];
}

- (BOOL)loadModelAtPath:(NSString *)path
          contextLength:(int32_t)contextLength
              gpuLayers:(int32_t)gpuLayers
                  error:(NSError **)error {
    [self unload];

    struct llama_model_params mparams;
    memset(&mparams, 0, sizeof(mparams));
    mparams.n_gpu_layers = gpuLayers;

    _model = llama_model_load_from_file([path fileSystemRepresentation], mparams);
    if (!_model) {
        if (error) *error = LlamaErr(@"模型加载失败：llama_model_load_from_file 返回 NULL（文件损坏或内存不足）");
        return NO;
    }
    _vocab = llama_model_get_vocab(_model);

    struct llama_context_params cparams;
    memset(&cparams, 0, sizeof(cparams));
    cparams.n_ctx = (uint32_t)contextLength;
    cparams.n_batch = 512;
    cparams.n_threads = 4;
    cparams.n_threads_batch = 4;
    cparams.offload_kqv = gpuLayers > 0;

    _ctx = llama_init_from_model(_model, cparams);
    if (!_ctx) {
        llama_model_free(_model); _model = nullptr; _vocab = nullptr;
        if (error) *error = LlamaErr(@"上下文创建失败：llama_init_from_model 返回 NULL（contextLength 过大？）");
        return NO;
    }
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

- (nullable NSString *)generateWithPrompt:(NSString *)prompt
                                 maxTokens:(int32_t)maxTokens
                               temperature:(float)temperature
                                       topP:(float)topP
                                   onToken:(void (^)(NSString *))onToken
                               cancelCheck:(BOOL (^)(void))cancelCheck
                                     error:(NSError **)error {
    if (![self isLoaded]) { if (error) *error = LlamaErr(@"模型未加载"); return nil; }

    // 必须有 chat template，否则明确报错，不默认套用 ChatML。
    const char *tmpl = llama_model_chat_template(_model, nullptr);
    if (!tmpl) { if (error) *error = LlamaErr(@"模型没有 chat template，无法格式化对话"); return nil; }

    llama_chat_message chat[1];
    chat[0].role = "user";
    chat[0].content = [prompt UTF8String];
    int32_t need = llama_chat_apply_template(tmpl, chat, 1, true, nullptr, 0);
    if (need <= 0) { if (error) *error = LlamaErr(@"chat template 应用失败"); return nil; }
    std::vector<char> formatted(need + 1, 0);
    int32_t written = llama_chat_apply_template(tmpl, chat, 1, true, formatted.data(), need + 1);
    if (written <= 0) { if (error) *error = LlamaErr(@"chat template 写入失败"); return nil; }

    // tokenize
    int32_t ntok = llama_tokenize(_vocab, formatted.data(), written, nullptr, 0, true, true);
    if (ntok <= 0) { if (error) *error = LlamaErr(@"tokenize 失败"); return nil; }
    std::vector<llama_token> tokens(ntok);
    llama_tokenize(_vocab, formatted.data(), written, tokens.data(), ntok, true, true);

    // sampler chain: top_p -> temp -> dist
    struct llama_sampler_chain_params sparams = llama_sampler_chain_default_params();
    struct llama_sampler *sampler = llama_sampler_chain_init(sparams);
    llama_sampler_chain_add(sampler, llama_sampler_init_top_p(topP, 1));
    llama_sampler_chain_add(sampler, llama_sampler_init_temp(temperature));
    llama_sampler_chain_add(sampler, llama_sampler_init_dist(1234));

    // prompt 评估：逐批 decode
    int32_t pos = 0;
    int32_t batchSize = llama_n_ctx(_ctx) > 512 ? 512 : (int32_t)llama_n_ctx(_ctx);
    for (int32_t i = 0; i < ntok; i += batchSize) {
        int32_t count = std::min(batchSize, ntok - i);
        struct llama_batch batch = llama_batch_get_one(tokens.data() + i, count);
        if (llama_decode(_ctx, batch) < 0) {
            llama_sampler_free(sampler);
            if (error) *error = LlamaErr(@"prompt decode 失败");
            return nil;
        }
        pos += count;
    }

    NSMutableString *output = [NSMutableString string];
    for (int i = 0; i < maxTokens; i++) {
        if (cancelCheck && cancelCheck()) break;
        llama_token id = llama_sampler_sample(sampler, _ctx, -1);
        if (id < 0 || llama_vocab_is_eog(_vocab, id)) break;

        char piece[128] = {0};
        int32_t n = llama_token_to_piece(_vocab, id, piece, sizeof(piece), 0, true);
        if (n > 0) {
            NSString *s = [[NSString alloc] initWithBytes:piece length:n encoding:NSUTF8StringEncoding];
            if (s) { [output appendString:s]; if (onToken) onToken(s); }
        }
        llama_sampler_accept(sampler, id);

        struct llama_batch next = llama_batch_get_one(&id, 1);
        // llama_batch_get_one 内部位置从 0 递增；这里用 pos 参数需要手动 batch：
        // 由于经典 decode 自动跟踪位置（pos=-1），直接使用即可。
        if (llama_decode(_ctx, next) < 0) break;
        pos++;
        if (pos >= (int32_t)llama_n_ctx(_ctx)) break; // 上下文溢出保护
    }

    llama_sampler_free(sampler);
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
