/* SPDX-License-Identifier: Apache-2.0 */
#define _GNU_SOURCE
#include <curl/curl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#if LIBCURL_VERSION_NUM < 0x075500
#error "market-alpaca requires libcurl 7.85.0 or newer"
#endif

#define ENDPOINT "https://data.alpaca.markets/v2/stocks/bars?"
enum result { RECEIVED, TRANSIENT, PERMANENT, TOO_LARGE, UNSAFE_RESPONSE };
enum { HINT_CAPACITY = 128, HEADER_BUDGET = 65536, CREDENTIAL_CAPACITY = 256 };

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

static int safe_credential(const char *value)
{
    if (!value || !*value || strnlen(value, CREDENTIAL_CAPACITY) == CREDENTIAL_CAPACITY) return 0;
    return value[strspn(value, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")] == '\0';
}

int market_alpaca_credentials_available(void)
{
    return safe_credential(getenv("APCA_API_KEY_ID")) && safe_credential(getenv("APCA_API_SECRET_KEY"));
}

int market_alpaca_contains_credential(const char *text, size_t bytes)
{
    const char *key = getenv("APCA_API_KEY_ID"), *secret = getenv("APCA_API_SECRET_KEY");
    return (safe_credential(key) && memmem(text, bytes, key, strlen(key))) ||
           (safe_credential(secret) && memmem(text, bytes, secret, strlen(secret)));
}

static int add_header(struct curl_slist **headers, const char *value)
{
    struct curl_slist *next = curl_slist_append(*headers, value);
    if (!next) return 0;
    *headers = next;
    return 1;
}

static int add_credential(struct curl_slist **headers, const char *prefix, const char *value)
{
    char header[32 + CREDENTIAL_CAPACITY];
    int n = snprintf(header, sizeof header, "%s: %s", prefix, value);
    return n > 0 && (size_t)n < sizeof header && add_header(headers, header);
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

int market_alpaca_get(const char *query, long timeout_ms, char *body, size_t capacity,
                      size_t *length, long *status, char *retry_after, char *rate_reset)
{
    *length = 0;
    *status = 0;
    retry_after[0] = rate_reset[0] = '\0';
    const char *key = getenv("APCA_API_KEY_ID"), *secret = getenv("APCA_API_SECRET_KEY");
    if (!safe_credential(key) || !safe_credential(secret) || getenv("SSLKEYLOGFILE")) return PERMANENT;
    /* Never send credential material in a URL, even if an opaque continuation
     * token or an input setting contains it. The credential alphabet is URL-safe. */
    if (market_alpaca_contains_credential(query, strlen(query))) return UNSAFE_RESPONSE;
    struct receipt receipt = {.body = body, .capacity = capacity,
                              .retry_after = retry_after, .rate_reset = rate_reset};
    enum result outcome = PERMANENT;
    CURL *curl = NULL;
    struct curl_slist *headers = NULL;
    char *url = NULL;
    if (timeout_ms < 1 || curl_global_init(CURL_GLOBAL_DEFAULT) != CURLE_OK) return PERMANENT;
    /* With NOSIGNAL, a synchronous resolver would defeat the timeout. */
    const curl_version_info_data *info = curl_version_info(CURLVERSION_NOW);
    if (!info || !(info->features & CURL_VERSION_ASYNCHDNS)) goto done;
    if (asprintf(&url, "%s%s", ENDPOINT, query) < 0) goto done;
    curl = curl_easy_init();
    if (!curl || !add_header(&headers, "Accept: application/json") ||
        !add_header(&headers, "Accept-Encoding: identity") ||
        !add_credential(&headers, "APCA-API-KEY-ID", key) ||
        !add_credential(&headers, "APCA-API-SECRET-KEY", secret)) goto done;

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
    SET(CURLOPT_PROXY, "");               /* Ignore ambient proxy configuration. */
    SET(CURLOPT_VERBOSE, 0L);             /* No credential-bearing curl tracing. */
    SET(CURLOPT_NOSIGNAL, 1L);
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
    if (outcome == RECEIVED && *status == 200) {
        if (market_alpaca_contains_credential(body, receipt.size)) {
            outcome = UNSAFE_RESPONSE;
        } else {
            *length = receipt.size;
        }
    }
done:
    if (curl) curl_easy_cleanup(curl);
    curl_slist_free_all(headers);
    free(url);
    curl_global_cleanup();
    return outcome;
}