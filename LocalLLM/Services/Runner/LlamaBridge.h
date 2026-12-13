#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 第四阶段重写版：离线、非流式、一次性最小测试桥接。
/// 与旧推理代码完全隔离。每次调用都重新加载模型 + 新建上下文，保证 KV cache 为空。
/// 不接 UI、不读会话、不读 chat template、无流式回调。
/// 采样用纯 argmax（temperature=0 / top_p=1 / rep=1.0 均为 no-op），绕开采样器 API 版本差异。
@interface LlamaBridge : NSObject

/// 运行一次性最小测试，返回完整日志文本。生成结果通过 lastOutput 读取。
- (NSString *)runMinimalTestWithModelPath:(NSString *)path;

/// 最近一次最小测试生成的文本（可能为空字符串）。
@property (nonatomic, strong, readonly) NSString *lastOutput;

@end

NS_ASSUME_NONNULL_END
