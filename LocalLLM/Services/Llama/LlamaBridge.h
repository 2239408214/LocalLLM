#import <Foundation/Foundation.h>

/// Objective-C++ 桥接：封装 llama.cpp C API，暴露干净的 ObjC 接口给 Swift。
/// 基于 llama.cpp commit 196ccf48（2026 master），使用新 sampler chain + batch_ext API。
@interface LlamaBridge : NSObject

/// 加载 GGUF。返回 YES 表示成功；失败通过 error 返回原因。
- (BOOL)loadModelAtPath:(NSString *)path
          contextLength:(int32_t)contextLength
              gpuLayers:(int32_t)gpuLayers
                  error:(NSError **)error;

/// 读取模型的 chat template；没有则返回 nil（调用方必须明确报错，不默认 ChatML）。
- (nullable NSString *)chatTemplate;

/// 读取模型描述。
- (nullable NSString *)modelDescription;

/// 生成文本，逐 token 通过 onToken 回调（在后台线程调用）。
/// cancelCheck 返回 YES 时中止生成。
- (nullable NSString *)generateWithPrompt:(NSString *)prompt
                                 maxTokens:(int32_t)maxTokens
                               temperature:(float)temperature
                                       topP:(float)topP
                                   onToken:(void (^_Nonnull)(NSString * _Nonnull token))onToken
                               cancelCheck:(BOOL (^_Nonnull)(void))cancelCheck
                                     error:(NSError **)error;

/// 卸载并释放 model/context/sampler。
- (void)unload;

@property (nonatomic, readonly) BOOL isLoaded;

@end
