#import "LlamaBridge.h"
#import "llama.h"
#include <cstring>
#include <cstdarg>
#include <cmath>
#include <vector>
#include <string>
#include <sys/stat.h>

@interface LlamaBridge () {
    NSString * _lastOutput;
}
@end

@implementation LlamaBridge

- (instancetype)init {
    if (self = [super init]) {
        _lastOutput = @"";
        llama_backend_init();
    }
    return self;
}

- (NSString *)lastOutput { return _lastOutput ?: @""; }

static void L(NSMutableString *s, NSString *fmt, ...) {
    va_list a; va_start(a, fmt);
    NSString *line = [[NSString alloc] initWithFormat:fmt arguments:a];
    va_end(a);
    [s appendFormat:@"%@\n", line];
    NSLog(@"[MIN] %@", line);
}

- (NSString *)runMinimalTestWithModelPath:(NSString *)path {
    NSMutableString *log = [NSMutableString string];
    _lastOutput = @"";

    // ---- 版本 / ABI 自检（头文件与静态库是否同源）----
    const char *ver = llama_version();
    L(log, @"========== MINIMAL TEST START ==========");
    L(log, @"llama_version(lib runtime) = %s", ver ? ver : "(null)");
    L(log, @"header LLAMA_SESSION_VERSION=%d LLAMA_STATE_SEQ_VERSION=%d",
      LLAMA_SESSION_VERSION, LLAMA_STATE_SEQ_VERSION);
    L(log, @"sizeof(model_params)=%zu sizeof(context_params)=%zu sizeof(batch)=%zu sizeof(token)=%zu sizeof(pos)=%zu",
      sizeof(struct llama_model_params), sizeof(struct llama_context_params),
      sizeof(struct llama_batch), sizeof(llama_token), sizeof(llama_pos));
    L(log, @"expected llama.cpp commit = 196ccf48fc73ff16df8fed486071afba1ff71031");
    L(log, @"NOTE: 若 llama_version 与头文件宏不一致，即为头文件/静态库混用");

    // ---- 文件路径与大小 ----
    L(log, @"GGUF path = %@", path);
    struct stat st; long long sz = 0;
    if (stat([path fileSystemRepresentation], &st) == 0) sz = st.st_size;
    L(log, @"GGUF size = %lld bytes (%.2f MB)", sz, sz / 1024.0 / 1024.0);
    if (sz <= 0) { L(log, @"ERROR: 文件不存在或为空，终止"); return log; }

    // ---- 固定参数 ----
    const int   CTX        = 1024;
    const int   MAX_TOKENS = 64;
    const int   GPU_LAYERS = 0;      // 纯 CPU
    const float TEMP       = 0.0f;   // greedy
    const float TOP_P      = 1.0f;
    const float REP        = 1.0f;
    L(log, @"PARAMS: gpu_layers=%d ctx=%d max_tokens=%d temperature=%.2f top_p=%.2f rep=%.2f (纯argmax)",
      GPU_LAYERS, CTX, MAX_TOKENS, TEMP, TOP_P, REP);

    // ---- 加载模型（CPU）----
    struct llama_model_params mp; memset(&mp, 0, sizeof(mp));
    mp.n_gpu_layers = GPU_LAYERS;
    L(log, @"loading model (CPU) ...");
    struct llama_model *model = llama_model_load_from_file([path fileSystemRepresentation], mp);
    if (!model) { L(log, @"ERROR: llama_model_load_from_file 返回 NULL"); return log; }
    char desc[256] = {0}; llama_model_desc(model, desc, sizeof(desc));
    L(log, @"model desc/arch = %s", desc);

    const struct llama_vocab *vocab = llama_model_get_vocab(model);
    const int n_vocab = llama_vocab_n_tokens(vocab);
    const int bos = llama_vocab_bos(vocab);
    const int eos = llama_vocab_eos(vocab);
    L(log, @"n_vocab=%d BOS=%d EOS=%d", n_vocab, bos, eos);

    // ---- 新建上下文（KV cache 必为空）----
    struct llama_context_params cp; memset(&cp, 0, sizeof(cp));
    cp.n_ctx = (uint32_t)CTX;
    cp.n_batch = 512;
    cp.n_threads = 4;
    cp.n_threads_batch = 4;
    cp.offload_kqv = false; // CPU
    struct llama_context *ctx = llama_init_from_model(model, cp);
    if (!ctx) { L(log, @"ERROR: llama_init_from_model 返回 NULL"); llama_model_free(model); return log; }
    L(log, @"context created, n_ctx=%u (fresh, KV cache empty)", llama_n_ctx(ctx));

    // ---- 硬编码 Prompt（不读 chat template）----
    const char *prompt =
        "<|im_start|>user\n"
        "你好，请只用一句话介绍自己。<|im_end|>\n"
        "<|im_start|>assistant\n";
    L(log, @"===== FULL PROMPT BEGIN =====");
    L(log, @"%@", [NSString stringWithUTF8String:prompt]);
    L(log, @"===== FULL PROMPT END =====");

    // ---- tokenize（add_special=true, parse_special=true）----
    int32_t n = llama_tokenize(vocab, prompt, (int32_t)strlen(prompt), NULL, 0, true, true);
    L(log, @"tokenize query = %d (负数=所需token数)", n);
    if (n < 0) n = -n;
    if (n <= 0) { L(log, @"ERROR: tokenize 返回 0"); llama_free(ctx); llama_model_free(model); return log; }
    std::vector<llama_token> toks(n);
    int32_t rn = llama_tokenize(vocab, prompt, (int32_t)strlen(prompt), toks.data(), n, true, true);
    if (rn < 0) rn = -rn;
    if (rn > 0 && rn <= n) toks.resize(rn);
    n = (int32_t)toks.size();
    L(log, @"prompt token count = %d", n);
    {
        NSMutableString *ids = [NSMutableString string];
        for (int i = 0; i < n; i++) {
            [ids appendFormat:@"%d ", toks[i]];
            if ((i + 1) % 16 == 0) [ids appendString:@"\n"];
        }
        L(log, @"PROMPT TOKEN IDS:\n%@", ids);
    }
    {
        std::vector<char> b(toks.size() * 8 + 64, 0);
        int32_t dn = llama_detokenize(vocab, toks.data(), n, b.data(), (int32_t)b.size(), true, true);
        NSString *rt = dn > 0 ? [[NSString alloc] initWithBytes:b.data() length:dn encoding:NSUTF8StringEncoding] : @"(fail)";
        L(log, @"detokenize roundtrip (验证特殊标记是否被识别为特殊token):\n%@", rt);
    }

    // ---- 构造 prompt batch（显式 pos / n_seq_id / seq_id / logits），并打印内部数据 ----
    std::vector<llama_pos> pos(n);
    std::vector<int32_t> nseq(n, 1);
    std::vector<llama_seq_id> seqv(n, 0);
    std::vector<llama_seq_id *> seqp(n);
    std::vector<int8_t> lg(n, 0);
    for (int i = 0; i < n; i++) { pos[i] = i; seqp[i] = &seqv[i]; }
    lg[n - 1] = 1; // 只对最后一个 token 取 logits
    struct llama_batch batch; memset(&batch, 0, sizeof(batch));
    batch.n_tokens = n;
    batch.token  = toks.data();
    batch.pos    = pos.data();
    batch.n_seq_id = nseq.data();
    batch.seq_id = seqp.data();
    batch.logits = lg.data();
    L(log, @"BATCH(prompt): n_tokens=%d", batch.n_tokens);
    for (int i = 0; i < n; i++) {
        L(log, @"  batch[%d] token=%d pos=%d n_seq_id=%d seq_id0=%d logits=%d",
          i, toks[i], (int)pos[i], nseq[i], (int)seqv[i], (int)lg[i]);
    }

    // ---- prompt decode ----
    int32_t d1 = llama_decode(ctx, batch);
    L(log, @"llama_decode(prompt) = %d", d1);
    llama_synchronize(ctx);
    if (d1 < 0) { L(log, @"ERROR: prompt decode 失败");
        llama_free(ctx); llama_model_free(model); return log; }

    // ---- 生成循环：纯 argmax（等价 greedy / temperature=0）----
    std::vector<llama_token> gen;
    NSString *stop = @"max_tokens";
    for (int i = 0; i < MAX_TOKENS; i++) {
        const float *logits = llama_get_logits_ith(ctx, -1);
        if (!logits) { L(log, @"ERROR: logits 为 NULL at i=%d", i); stop = @"logits_null"; break; }

        int arg = 0; float mx = logits[0]; bool nan = false;
        for (int v = 1; v < n_vocab; v++) {
            if (std::isnan(logits[v])) nan = true;
            if (logits[v] > mx) { mx = logits[v]; arg = v; }
        }
        double sum = 0;
        for (int v = 0; v < n_vocab; v++) sum += exp((double)(logits[v] - mx));
        double prob = exp((double)(logits[arg] - mx)) / sum;

        char pb[256] = {0};
        int pn = llama_token_to_piece(vocab, arg, pb, sizeof(pb), 0, false);
        NSString *ptxt = pn > 0 ? [[NSString alloc] initWithBytes:pb length:pn encoding:NSUTF8StringEncoding] : @"";
        if (i < 30) {
            L(log, @"out[%d] id=%d text=%@ prob=%.4f isBOS=%d isEOS=%d nan=%d",
              i, arg, ptxt, prob, (arg == bos), (arg == eos), nan);
        }

        if (arg == eos) { stop = @"eos"; if (i < 30) L(log, @"  -> 命中 EOS，停止"); break; }
        gen.push_back(arg);

        // 增量喂回：显式 pos = prompt长度 + 已生成数
        std::vector<llama_token> one = { arg };
        std::vector<llama_pos> p1 = { (llama_pos)(n + i) };
        std::vector<int32_t> ns1 = { 1 };
        std::vector<llama_seq_id> sv1 = { 0 };
        std::vector<llama_seq_id *> sp1 = { &sv1[0] };
        std::vector<int8_t> lg1 = { 1 };
        struct llama_batch b2; memset(&b2, 0, sizeof(b2));
        b2.n_tokens = 1; b2.token = one.data(); b2.pos = p1.data();
        b2.n_seq_id = ns1.data(); b2.seq_id = sp1.data(); b2.logits = lg1.data();
        if (i < 5) L(log, @"  batch(gen)[%d] token=%d pos=%d logits=1", i, arg, (int)p1[0]);
        int32_t d2 = llama_decode(ctx, b2);
        if (i < 5) L(log, @"  llama_decode(gen i=%d) = %d", i, d2);
        llama_synchronize(ctx);
        if (d2 < 0) { stop = @"decode_failed"; L(log, @"ERROR: 生成 decode 失败 at i=%d", i); break; }
        if (n + i + 1 >= CTX) { stop = @"context_full"; L(log, @"上下文已满，停止"); break; }
    }
    L(log, @"STOP REASON = %@", stop);

    // ---- 最终文本 ----
    if (!gen.empty()) {
        std::vector<char> ob(gen.size() * 8 + 128, 0);
        int32_t dn = llama_detokenize(vocab, gen.data(), (int32_t)gen.size(),
                                      ob.data(), (int32_t)ob.size(), false, false);
        _lastOutput = dn > 0 ? [[NSString alloc] initWithBytes:ob.data() length:dn encoding:NSUTF8StringEncoding] : @"";
        L(log, @"generated token count = %d", (int)gen.size());
        L(log, @"FINAL OUTPUT:\n%@", _lastOutput);
    } else {
        L(log, @"未生成任何 token");
    }

    // ---- 释放 ----
    llama_free(ctx);
    llama_model_free(model);
    L(log, @"model + context 已释放");
    L(log, @"========== MINIMAL TEST END ==========");
    return log;
}

@end
