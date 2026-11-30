#include "ort_shim.h"
#include <onnxruntime_c_api.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

static const OrtApi *api(void) {
    static const OrtApi *a = NULL;
    if (!a) a = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    return a;
}
static OrtEnv *env(void) {
    static OrtEnv *e = NULL;
    if (!e) { if (api()->CreateEnv(ORT_LOGGING_LEVEL_ERROR, "mogu", &e)) e = NULL; }
    return e;
}
static void ign(OrtStatus *s) { if (s) api()->ReleaseStatus(s); }
struct OrtShimModel { OrtSession *session; char *inName; char *outName; };

static int fail(OrtStatus *s, char *err, size_t n) {
    if (!s) return 0;
    if (err && n) snprintf(err, n, "%s", api()->GetErrorMessage(s));
    api()->ReleaseStatus(s);
    return 1;
}

OrtShimModel *ort_shim_load(const char *path, int threads, char *err, size_t errlen) {
    const OrtApi *a = api();
    if (!a || !env()) { if (err) snprintf(err, errlen, "onnxruntime 起不来"); return NULL; }
    OrtSessionOptions *o = NULL;
    if (fail(a->CreateSessionOptions(&o), err, errlen)) return NULL;
    ign(a->SetIntraOpNumThreads(o, threads));
    ign(a->SetInterOpNumThreads(o, 1));
    ign(a->SetSessionGraphOptimizationLevel(o, ORT_ENABLE_ALL));
    // 每张图尺寸都不一样：内存池和“按上次的形状预留”只会越攒越大（实测一个子进程 360 MB），关掉
    ign(a->DisableCpuMemArena(o));
    ign(a->DisableMemPattern(o));
    OrtSession *s = NULL;
    int bad = fail(a->CreateSession(env(), path, o, &s), err, errlen);
    a->ReleaseSessionOptions(o);
    if (bad) return NULL;
    OrtAllocator *al = NULL; ign(a->GetAllocatorWithDefaultOptions(&al));
    char *in = NULL, *out = NULL;
    ign(a->SessionGetInputName(s, 0, al, &in));
    ign(a->SessionGetOutputName(s, 0, al, &out));
    OrtShimModel *m = calloc(1, sizeof *m);
    m->session = s; m->inName = strdup(in); m->outName = strdup(out);
    ign(a->AllocatorFree(al, in)); ign(a->AllocatorFree(al, out));
    return m;
}

void ort_shim_free(OrtShimModel *m) {
    if (!m) return;
    api()->ReleaseSession(m->session);
    free(m->inName); free(m->outName); free(m);
}

char *ort_shim_meta(OrtShimModel *m, const char *key) {
    const OrtApi *a = api();
    OrtModelMetadata *md = NULL;
    if (a->SessionGetModelMetadata(m->session, &md)) return NULL;
    OrtAllocator *al = NULL; ign(a->GetAllocatorWithDefaultOptions(&al));
    char *v = NULL, *r = NULL;
    OrtStatus *s = a->ModelMetadataLookupCustomMetadataMap(md, al, key, &v);
    if (!s && v) { r = strdup(v); ign(a->AllocatorFree(al, v)); }
    if (s) a->ReleaseStatus(s);
    a->ReleaseModelMetadata(md);
    return r;
}

int ort_shim_run(OrtShimModel *m, const float *input, const int64_t *shape, size_t ndim,
                 float **out, int64_t *outShape, size_t *outDim, char *err, size_t errlen) {
    const OrtApi *a = api();
    OrtMemoryInfo *mi = NULL;
    if (fail(a->CreateCpuMemoryInfo(OrtDeviceAllocator, OrtMemTypeDefault, &mi), err, errlen)) return 1;
    size_t n = 1; for (size_t i = 0; i < ndim; i++) n *= (size_t)shape[i];
    OrtValue *in = NULL, *res = NULL;
    int rc = 1;
    if (fail(a->CreateTensorWithDataAsOrtValue(mi, (void *)input, n * sizeof(float), shape, ndim, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &in), err, errlen)) goto done;
    const char *inN[1] = { m->inName }, *outN[1] = { m->outName };
    if (fail(a->Run(m->session, NULL, inN, (const OrtValue *const *)&in, 1, outN, 1, &res), err, errlen)) goto done;
    OrtTensorTypeAndShapeInfo *info = NULL;
    if (fail(a->GetTensorTypeAndShape(res, &info), err, errlen)) goto done;
    size_t d = 0; ign(a->GetDimensionsCount(info, &d));
    if (d > 4) d = 4;
    ign(a->GetDimensions(info, outShape, d));
    size_t cnt = 0; ign(a->GetTensorShapeElementCount(info, &cnt));
    a->ReleaseTensorTypeAndShapeInfo(info);
    float *p = NULL;
    if (fail(a->GetTensorMutableData(res, (void **)&p), err, errlen)) goto done;
    *out = malloc(cnt * sizeof(float));
    memcpy(*out, p, cnt * sizeof(float));
    *outDim = d;
    rc = 0;
done:
    if (in) a->ReleaseValue(in);
    if (res) a->ReleaseValue(res);
    a->ReleaseMemoryInfo(mi);
    return rc;
}
