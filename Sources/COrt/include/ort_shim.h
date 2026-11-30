// ONNX Runtime 的一层很薄的 C 封装：Swift 只调这几个函数（C API 是一张函数指针表，在 Swift 里直接用太啰嗦）。
// 只用 CPU，不用 CoreML / GPU（苹果那套识别栈坏了才换的，别再绕回去）。
#pragma once
#include <stdint.h>
#include <stddef.h>

typedef struct OrtShimModel OrtShimModel;

/// 载入模型。threads：每次推理用几个线程。失败返回 NULL，err 里写原因
OrtShimModel *ort_shim_load(const char *path, int threads, char *err, size_t errlen);
void ort_shim_free(OrtShimModel *m);
/// 模型里自带的说明（识别模型的字表在 "character" 里）。没有返回 NULL；返回的字符串要 free
char *ort_shim_meta(OrtShimModel *m, const char *key);
/// 跑一次：输入 float32 NCHW（shape 4 维），输出第一个结果。out 由 malloc 分配，调用方 free；outShape 最多 4 维
/// 成功返回 0
int ort_shim_run(OrtShimModel *m, const float *input, const int64_t *shape, size_t ndim,
                 float **out, int64_t *outShape, size_t *outDim, char *err, size_t errlen);
