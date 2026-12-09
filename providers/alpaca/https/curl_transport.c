/* SPDX-License-Identifier: Apache-2.0 */
#include <curl/curl.h>
#include <stdint.h>
#include <string.h>
#include <strings.h>

#if LIBCURL_VERSION_NUM < 0x075700
#error "market-alpaca requires libcurl 7.87.0 or newer"
#endif

enum result { RECEIVED, TRANSIENT, PERMANENT, TOO_LARGE };
enum { HINT_CAPACITY = 128, HEADER_BUDGET = 65536 };

struct receipt {
    char *body;
    size_t capacity, size, header_bytes;
    char *retry_after, *rate_reset;
    int retry_seen, reset_seen, limit_hit;
};

static size_t body_chunk(char *data, size_t size, size_t count, void *user)
{
    struct receipt *r = user;
    if (size && count > (r->capacity - r->size) / size) {
        r->limit_hit = 1;
        return 0;
    }
    size_t bytes = size * count;
    memcpy(r->body + r->size, data, bytes);
    r->size += bytes;
    return bytes;
}

static void set_hint(char *target, int *seen, const char *begin, const char *end)
{
    if (*seen) { /* Duplicate single-valued header: ambiguous, ignore it. */
        target[0] = '\0';
        return;
    }
    *seen = 1;
    while (begin < end && (*begin == ' ' || *begin == '\t')) ++begin;
    while (end > begin && (end[-1] == '\r' || end[-1] == '\n' ||
                           end[-1] == ' ' || end[-1] == '\t')) --end;
    size_t len = (size_t)(end - begin);
    if (len < HINT_CAPACITY && !memchr(begin, '\0', len)) {
        memcpy(target, begin, len);
        target[len] = '\0';
    } else if (len >= HINT_CAPACITY) {
        /* Valid huge delay/reset fields must not be treated as no hint. */
        size_t i = 0;
        while (i < len && begin[i] >= '0' && begin[i] <= '9') ++i;
        if (i == len) {
            while (len > 1 && *begin == '0') { ++begin; --len; }
            if (len < HINT_CAPACITY) {
                memcpy(target, begin, len);
                target[len] = '\0';
            } else {
                strcpy(target, "99999999999999999999");
            }
        }
    }
}

static size_t header_line(char *data, size_t size, size_t count, void *user)
{
    struct receipt *r = user;
    if (size && count > (HEADER_BUDGET - r->header_bytes) / size) {
        r->limit_hit = 1;
        return 0;
    }
    size_t bytes = size * count;
    r->header_bytes += bytes;
    if (bytes >= 5 && !memcmp(data, "HTTP/", 5)) {
        /* Another header block (e.g. 100 or 103 before the final response). */
        r->retry_after[0] = r->rate_reset[0] = '\0';
        r->retry_seen = r->reset_seen = 0;
    } else if (bytes >= 12 && !strncasecmp(data, "Retry-After:", 12)) {
        set_hint(r->retry_after, &r->retry_seen, data + 12, data + bytes);
    } else if (bytes >= 18 && !strncasecmp(data, "X-RateLimit-Reset:", 18)) {
        set_hint(r->rate_reset, &r->reset_seen, data + 18, data + bytes);
    }
    return bytes;
}

static int add_header(struct curl_slist **headers, const char *value)
{
    struct curl_slist *next = curl_slist_append(*headers, value);
    if (!next) return 0;
    *headers = next;
    return 1;
}

static enum result classify(CURLcode code, long status, int limit_hit)
{
    if (limit_hit) return TOO_LARGE;
    if (code == CURLE_OK) return RECEIVED;
    switch (code) {
        case CURLE_COULDNT_RESOLVE_HOST:
        case CURLE_COULDNT_CONNECT:
        case CURLE_OPERATION_TIMEDOUT:
        case CURLE_SEND_ERROR:
        case CURLE_RECV_ERROR:
        case CURLE_GOT_NOTHING:
        case CURLE_PARTIAL_FILE:
        case CURLE_HTTP2:
        case CURLE_HTTP2_STREAM:
            /* Only HTTP 200 needs a complete body. Preserve known error
             * statuses and rate hints even if their body was interrupted. */
            if (status >= 300 && status <= 599) return RECEIVED;
            return TRANSIENT;
        default:
            /* Includes certificate, hostname and all other TLS errors. */
            return PERMANENT;
    }
}

/* Called once, under the Ada runtime owner's lock, after TLS policy checks.
 * Keep that reference for the process lifetime: global cleanup does not wait
 * for libcurl's resolver threads and must not run during other clients' work. */
int market_alpaca_curl_init(void)
{
    if (curl_global_init(CURL_GLOBAL_DEFAULT) != CURLE_OK) return 0;
    const curl_version_info_data *info = curl_version_info(CURLVERSION_NOW);
    return info && (info->features & CURL_VERSION_ASYNCHDNS);
}

int market_alpaca_get(const char *url, const char *trust_file, const char *key_header,
                      const char *secret_header, long timeout_ms, char *body, size_t capacity,
                      size_t *length, long *status, char *retry_after, char *rate_reset)
{
    *length = 0;
    *status = 0;
    retry_after[0] = rate_reset[0] = '\0';
    if (timeout_ms < 1) return PERMANENT;
    struct receipt receipt = {.body = body, .capacity = capacity,
                              .retry_after = retry_after, .rate_reset = rate_reset};
    enum result outcome = PERMANENT;
    CURL *curl = curl_easy_init();
    struct curl_slist *headers = NULL;
    if (!curl || !add_header(&headers, "Accept: application/json") ||
        !add_header(&headers, "Accept-Encoding: identity") ||
        !add_header(&headers, key_header) || !add_header(&headers, secret_header)) goto done;

#define SET(option, value) if (curl_easy_setopt(curl, option, value) != CURLE_OK) goto done
    SET(CURLOPT_URL, url);
    SET(CURLOPT_HTTPGET, 1L);
    /* A fresh HTTP/1.1 handle avoids hidden HTTP/2 stream retries and
     * stale pooled connections. All retries belong to the collector. */
    SET(CURLOPT_HTTP_VERSION, CURL_HTTP_VERSION_1_1);
    SET(CURLOPT_PROTOCOLS_STR, "https");
    SET(CURLOPT_FOLLOWLOCATION, 0L);
    SET(CURLOPT_SSL_VERIFYPEER, 1L);
    SET(CURLOPT_SSL_VERIFYHOST, 2L);
    if (*trust_file) { SET(CURLOPT_CAINFO, trust_file); }
    SET(CURLOPT_PROXY, "");               /* Ignore ambient proxy configuration. */
    SET(CURLOPT_VERBOSE, 0L);             /* No credential-bearing curl tracing. */
    SET(CURLOPT_NOSIGNAL, 1L);
    /* On timeout, do not join a still-blocked threaded resolver. Its internal
     * resources are released when it returns; libcurl remains loaded. */
    SET(CURLOPT_QUICK_EXIT, 1L);
    SET(CURLOPT_TIMEOUT_MS, timeout_ms);
    SET(CURLOPT_CONNECTTIMEOUT_MS, timeout_ms);
    SET(CURLOPT_HTTPHEADER, headers);
    SET(CURLOPT_HTTP_CONTENT_DECODING, 0L);
    SET(CURLOPT_WRITEFUNCTION, body_chunk);
    SET(CURLOPT_WRITEDATA, &receipt);
    SET(CURLOPT_HEADERFUNCTION, header_line);
    SET(CURLOPT_HEADERDATA, &receipt);
#undef SET

    CURLcode code = curl_easy_perform(curl);
    if (curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, status) != CURLE_OK) goto done;
    outcome = classify(code, *status, receipt.limit_hit);
    if (outcome == RECEIVED && *status == 200) *length = receipt.size;
done:
    if (curl) curl_easy_cleanup(curl);
    curl_slist_free_all(headers);
    return outcome;
}