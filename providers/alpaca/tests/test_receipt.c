/* SPDX-License-Identifier: Apache-2.0 */
/* Test the actual libcurl callbacks and policy without opening a socket.
 * Rename exported functions to avoid colliding with the GPR import. */
#define market_alpaca_get synthetic_get
#define market_alpaca_credentials_available synthetic_credentials_available
#define market_alpaca_contains_credential synthetic_contains_credential
#include "../https/curl_transport.c"
#include <assert.h>

static void header(struct receipt *r, const char *text)
{
    size_t len = strlen(text);
    assert(header_line((char *)text, 1, len, r) == len);
}

int main(void)
{
    char storage[5] = {0, 0, 0, 0, 'X'};
    char retry[HINT_CAPACITY] = "", reset[HINT_CAPACITY] = "";
    struct receipt r = {.body = storage, .capacity = sizeof storage - 1,
                        .retry_after = retry, .rate_reset = reset};
    assert(body_chunk("a\0", 2, 1, &r) == 2);
    assert(body_chunk("bc", 1, 2, &r) == 2);
    assert(body_chunk("!", 1, 1, &r) == 0 && r.limit_hit && r.size == 4);
    assert(!memcmp(storage, "a\0bcX", sizeof storage));
    assert(body_chunk("!", SIZE_MAX, SIZE_MAX, &r) == 0);

    header(&r, "HTTP/2 103\r\n");
    header(&r, "Retry-After: 600\r\n");
    header(&r, "HTTP/2 429\r\n");
    assert(*retry == '\0');
    header(&r, "rEtRy-AfTeR:\t3 \r\n");
    header(&r, "X-RateLimit-Reset: 1704171604\r\n");
    assert(!strcmp(retry, "3") && !strcmp(reset, "1704171604"));
    header(&r, "Retry-After: 4\r\n");
    assert(*retry == '\0');
    header(&r, "HTTP/2 503\r\n");
    char huge[512];
    memset(huge, '9', sizeof huge);
    memcpy(huge, "Retry-After: ", 13);
    huge[sizeof huge - 1] = '\0';
    header(&r, huge);
    assert(!strcmp(retry, "99999999999999999999"));
    r.limit_hit = 0;
    assert(header_line("!", HEADER_BUDGET, 1, &r) == 0 && r.limit_hit);

    assert(classify(CURLE_WRITE_ERROR, 200, 1) == TOO_LARGE);
    assert(classify(CURLE_OK, 302, 0) == RECEIVED);
    assert(classify(CURLE_OPERATION_TIMEDOUT, 403, 0) == RECEIVED);
    assert(classify(CURLE_RECV_ERROR, 429, 0) == RECEIVED);
    assert(classify(CURLE_PARTIAL_FILE, 503, 0) == RECEIVED);
    assert(classify(CURLE_OPERATION_TIMEDOUT, 0, 0) == TRANSIENT);
    assert(classify(CURLE_PARTIAL_FILE, 200, 0) == TRANSIENT);
    assert(classify(CURLE_PEER_FAILED_VERIFICATION, 0, 0) == PERMANENT);
    assert(classify(CURLE_SSL_CONNECT_ERROR, 0, 0) == PERMANENT);
    assert(!safe_credential("synthetic\r\ninvalid") && !safe_credential("") && !safe_credential(NULL));
    assert(safe_credential("invented-key.for_offline-test"));

    size_t length;
    long status;
    assert(setenv("APCA_API_KEY_ID", "synthetic-key-id", 1) == 0);
    assert(setenv("APCA_API_SECRET_KEY", "synthetic-never-save-secret", 1) == 0);
    assert(unsetenv("SSLKEYLOGFILE") == 0);
    assert(synthetic_credentials_available());
    assert(synthetic_get("page_token=synthetic-never-save-secret", 100, storage, 4,
                         &length, &status, retry, reset) == UNSAFE_RESPONSE);
    assert(!length && !status && !*retry && !*reset);
    const char echoed[] = "abc\0synthetic-never-save-secret\0";
    assert(synthetic_contains_credential(echoed, sizeof echoed));
    puts("Native receipt and credential policy checks passed (no network)");
    return 0;
}