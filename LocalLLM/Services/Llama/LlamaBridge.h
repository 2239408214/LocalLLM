#import <Foundation/Foundation.h>

/// Objective-C++ 桥接：封装 llama.cpp C API，暴露干净的 ObjC 接口给 Swift。
/// 基于 llama.cpp commit 196ccf48（2026 master）。
@interface LegacyLlamaBridge : NSObject

/// 最近一次生成的完整诊断日志（路径/大小/template/prompt/token/decode/采样/EOS 等）。
/// 每次 generate 调用都会重写；Swift 侧在生成结束后读取并显示。
@property (nonatomic, strong, readonly) NSString *lastDiagnostics;

- (BOOL)loadModelAtPath:(NSString *)path
          contextLength:(int32_t)contextLength
              gpuLayers:(int32_t)gpuLayers
                  error:(NSError **)error;

- (nullable NSString *)chatTemplate;
- (nullable NSString *)modelDescription;

- (nullable NSString *)generateWithPrompt:(NSString *)prompt
                                 maxTokens:(int32_t)maxTokens
                               temperature:(float)temperature
                                       topP:(float)topP
                           repetitionPenalty:(float)repetitionPenalty
                                   onToken:(void (^_Nonnull)(NSString * _Nonnull token))onToken
                               cancelCheck:(BOOL (^_Nonnull)(void))cancelCheck
                                     error:(NSError **)error;

/// 调试：用硬编码 Qwen prompt 生成（绕过 chat template），返回诊断日志。
- (nullable NSString *)generateHardcodedPrompt:(int32_t)maxTokens
                              temperature:(float)temperature
                                      topP:(float)topP
                          repetitionPenalty:(float)repetitionPenalty
                                  onToken:(void (^_Nonnull)(NSString *))onToken
                              cancelCheck:(BOOL (^_Nonnull)(void))cancelCheck
                                    error:(NSError **)error;

- (void)unload;
@property (nonatomic, readonly) BOOL isLoaded;

@end
