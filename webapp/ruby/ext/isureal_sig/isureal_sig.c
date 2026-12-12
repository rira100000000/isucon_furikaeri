/*
 * 画像 URL の署名: "{exp}:{imageId}" に HMAC-SHA256 を N 回重ねる（仕様 §8.4）。
 *
 * Ruby の OpenSSL::HMAC で 1 回約 8ms かかっていたものを、次の 2 点で速くする。
 *  - HMAC の ipad / opad を処理した SHA256 の途中状態を 1 度だけ作り、毎回それを複製して使う
 *    （1 回の HMAC が SHA256 の圧縮 2 回で済む）
 *  - 計算中は GVL を手放し、ほかの Ruby スレッドを止めない
 */
#include <ruby.h>
#include <ruby/thread.h>
#include <openssl/sha.h>
#include <string.h>

#define MAX_KEY 64
#define MAX_MSG 512

struct sig_job {
    unsigned char key[MAX_KEY];
    size_t key_len;
    unsigned char msg[MAX_MSG];
    size_t msg_len;
    long iterations;
    unsigned char out[SHA256_DIGEST_LENGTH];
};

static void *
sig_compute(void *arg)
{
    struct sig_job *job = arg;
    unsigned char block[SHA256_CBLOCK], pad[SHA256_CBLOCK];
    unsigned char inner[SHA256_DIGEST_LENGTH];
    SHA256_CTX ipad_ctx, opad_ctx, ctx;
    int i;
    long n;

    memset(block, 0, sizeof(block));
    memcpy(block, job->key, job->key_len); /* 鍵は 32 バイトなのでハッシュし直さない */

    for (i = 0; i < SHA256_CBLOCK; i++) pad[i] = block[i] ^ 0x36;
    SHA256_Init(&ipad_ctx);
    SHA256_Update(&ipad_ctx, pad, SHA256_CBLOCK);
    for (i = 0; i < SHA256_CBLOCK; i++) pad[i] = block[i] ^ 0x5c;
    SHA256_Init(&opad_ctx);
    SHA256_Update(&opad_ctx, pad, SHA256_CBLOCK);

    /* 1 回目は "{exp}:{imageId}"、2 回目以降は前回の結果（32 バイト）を入力にする */
    ctx = ipad_ctx;
    SHA256_Update(&ctx, job->msg, job->msg_len);
    SHA256_Final(inner, &ctx);
    ctx = opad_ctx;
    SHA256_Update(&ctx, inner, SHA256_DIGEST_LENGTH);
    SHA256_Final(job->out, &ctx);

    for (n = 1; n < job->iterations; n++) {
        ctx = ipad_ctx;
        SHA256_Update(&ctx, job->out, SHA256_DIGEST_LENGTH);
        SHA256_Final(inner, &ctx);
        ctx = opad_ctx;
        SHA256_Update(&ctx, inner, SHA256_DIGEST_LENGTH);
        SHA256_Final(job->out, &ctx);
    }
    return NULL;
}

/* Isureal::SigExt.iterated_hmac(key, message, iterations) -> 32 バイトの String */
static VALUE
sig_iterated_hmac(VALUE self, VALUE key, VALUE message, VALUE iterations)
{
    struct sig_job job;

    StringValue(key);
    StringValue(message);
    if (RSTRING_LEN(key) > MAX_KEY) rb_raise(rb_eArgError, "key too long");
    if (RSTRING_LEN(message) > MAX_MSG) rb_raise(rb_eArgError, "message too long");
    job.iterations = NUM2LONG(iterations);
    if (job.iterations < 1) rb_raise(rb_eArgError, "iterations must be positive");

    /* GVL を手放す前に Ruby の文字列から複製しておく（GC が動いても安全） */
    job.key_len = RSTRING_LEN(key);
    memcpy(job.key, RSTRING_PTR(key), job.key_len);
    job.msg_len = RSTRING_LEN(message);
    memcpy(job.msg, RSTRING_PTR(message), job.msg_len);

    rb_thread_call_without_gvl(sig_compute, &job, RUBY_UBF_IO, NULL);
    return rb_str_new((const char *)job.out, SHA256_DIGEST_LENGTH);
}

void
Init_isureal_sig(void)
{
    VALUE isureal = rb_define_module("Isureal");
    VALUE ext = rb_define_module_under(isureal, "SigExt");
    rb_define_module_function(ext, "iterated_hmac", sig_iterated_hmac, 3);
}
