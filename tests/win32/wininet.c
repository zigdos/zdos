/* WININET: WININET.ZDL as an updater or a downloader uses it, against
   an HTTP server of its own on 127.0.0.1: GETs (chunked), headers,
   redirects followed and not, a POST in pieces, a URL in one call,
   URLs cracked and made, the connection's state, cookies. Built with
   -lws2 */
#include <winsock2.h>
#include <windows.h>
#include <wininet.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

#define PORT 18080

#define fail(w) why("%s", w)

/* THE SERVER: one connection at a time; GET /chunked, POST /echo,
   GET /moved (302 to /chunked) */

static HANDLE ready;

static void reply(SOCKET c, const char *s, int n) {
    while (n > 0) {
        int k = send(c, s, n, 0);
        if (k <= 0)
            return;
        s += k, n -= k;
    }
}

static void serve(SOCKET c) {
    static char req[8192];
    int got = 0;
    char *end = NULL;
    while (got < (int)sizeof req - 1) {
        int k = recv(c, req + got, sizeof req - 1 - got, 0);
        if (k <= 0)
            return;
        got += k;
        req[got] = 0;
        if ((end = strstr(req, "\r\n\r\n")) != NULL)
            break;
    }
    if (!end)
        return;
    char *body = end + 4;
    int length = 0;
    const char *cl = strstr(req, "Content-Length: ");
    if (cl && cl < end)
        length = atoi(cl + 16);
    while (got - (int)(body - req) < length && got < (int)sizeof req - 1) {
        int k = recv(c, req + got, sizeof req - 1 - got, 0);
        if (k <= 0)
            return;
        got += k;
    }
    if (strncmp(req, "GET /chunked ", 13) == 0) {
        const char *r = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nX-Test: one\r\nX-Test: two\r\n"
                        "Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n"
                        "7\r\nHello, \r\n8;ext=1\r\nWinINet!\r\n0\r\n\r\n";
        reply(c, r, (int)strlen(r));
    } else if (strncmp(req, "GET /moved ", 11) == 0) {
        const char *r = "HTTP/1.1 302 Found\r\nLocation: /chunked\r\nContent-Length: 5\r\n\r\nmoved";
        reply(c, r, (int)strlen(r));
    } else if (strncmp(req, "POST /echo ", 11) == 0) {
        char head[160];
        int n = snprintf(head, sizeof head,
                         "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: %d\r\n\r\n",
                         length);
        reply(c, head, n);
        reply(c, body, length);
    } else {
        const char *r = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n";
        reply(c, r, (int)strlen(r));
    }
}

static DWORD WINAPI server(LPVOID arg) {
    (void)arg;
    SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    struct sockaddr_in at;
    memset(&at, 0, sizeof at);
    at.sin_family = AF_INET;
    at.sin_port = htons(PORT);
    at.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (s == INVALID_SOCKET || bind(s, (struct sockaddr *)&at, sizeof at) != 0 || listen(s, 4) != 0) {
        SetEvent(ready);
        return 1;
    }
    SetEvent(ready);
    for (;;) {
        SOCKET c = accept(s, NULL, NULL);
        if (c == INVALID_SOCKET)
            return 1;
        serve(c);
        closesocket(c);
    }
}

/* THE CLIENT */

static int read_all(HINTERNET r, char *out, int cap) {
    int n = 0;
    for (;;) {
        DWORD got = 0;
        /* small pieces, chunks cut across: */
        if (!InternetReadFile(r, out + n, 5, &got))
            return -1;
        if (got == 0)
            break;
        n += (int)got;
        if (n >= cap - 5)
            return -1;
    }
    out[n] = 0;
    return n;
}

static char text[4096];

static const char *http(void) {
    WSADATA wsa;
    if (WSAStartup(MAKEWORD(2, 2), &wsa) != 0)
        return fail("WSAStartup");
    ready = CreateEventA(NULL, TRUE, FALSE, NULL);
    if (!CreateThread(NULL, 0, server, NULL, 0, NULL))
        return fail("CreateThread");
    WaitForSingleObject(ready, 5000);

    HINTERNET net = InternetOpenA("INETWIN/1.0", INTERNET_OPEN_TYPE_DIRECT, NULL, NULL, 0);
    if (!net)
        return fail("InternetOpen");
    HINTERNET con = InternetConnectA(net, "127.0.0.1", PORT, NULL, NULL, INTERNET_SERVICE_HTTP, 0, 0);
    if (!con)
        return fail("InternetConnect");

    /* a chunked GET: */
    HINTERNET r = HttpOpenRequestA(con, "GET", "/chunked", NULL, NULL, NULL, INTERNET_FLAG_RELOAD, 0);
    if (!r)
        return fail("HttpOpenRequest");
    if (!HttpAddRequestHeadersA(r, "X-Client: inetwin\r\n", (DWORD)-1, HTTP_ADDREQ_FLAG_ADD))
        return fail("HttpAddRequestHeaders");
    if (!HttpSendRequestA(r, NULL, 0, NULL, 0))
        return fail("HttpSendRequest");
    DWORD status = 0, len = sizeof status;
    if (!HttpQueryInfoA(r, HTTP_QUERY_STATUS_CODE | HTTP_QUERY_FLAG_NUMBER, &status, &len, NULL) || status != 200)
        return fail("status 200");
    len = sizeof text;
    if (!HttpQueryInfoA(r, HTTP_QUERY_STATUS_TEXT, text, &len, NULL) || strcmp(text, "OK") != 0)
        return fail("status text");
    len = 4;
    if (HttpQueryInfoA(r, HTTP_QUERY_CONTENT_TYPE, text, &len, NULL) || GetLastError() != ERROR_INSUFFICIENT_BUFFER ||
        len != sizeof "text/plain")
        return fail("content-type size");
    len = sizeof text;
    if (!HttpQueryInfoA(r, HTTP_QUERY_CONTENT_TYPE, text, &len, NULL) || strcmp(text, "text/plain") != 0 ||
        len != strlen("text/plain"))
        return fail("content-type");
    DWORD index = 0;
    strcpy(text, "X-Test");
    len = sizeof text;
    if (!HttpQueryInfoA(r, HTTP_QUERY_CUSTOM, text, &len, &index) || strcmp(text, "one") != 0 || index != 1)
        return fail("custom header 0");
    strcpy(text, "X-Test");
    len = sizeof text;
    if (!HttpQueryInfoA(r, HTTP_QUERY_CUSTOM, text, &len, &index) || strcmp(text, "two") != 0 || index != 2)
        return fail("custom header 1");
    strcpy(text, "X-Test");
    len = sizeof text;
    if (HttpQueryInfoA(r, HTTP_QUERY_CUSTOM, text, &len, &index) || GetLastError() != ERROR_HTTP_HEADER_NOT_FOUND)
        return fail("custom header 2");
    len = sizeof text;
    if (!HttpQueryInfoA(r, HTTP_QUERY_RAW_HEADERS_CRLF, text, &len, NULL) || strncmp(text, "HTTP/1.1 200 OK\r\n", 17) != 0 ||
        !strstr(text, "\r\nX-Test: two\r\n"))
        return fail("raw headers crlf");
    len = sizeof text;
    if (!HttpQueryInfoA(r, HTTP_QUERY_RAW_HEADERS, text, &len, NULL) || strcmp(text, "HTTP/1.1 200 OK") != 0 ||
        strcmp(text + strlen(text) + 1, "Content-Type: text/plain") != 0)
        return fail("raw headers");
    len = sizeof text;
    if (!HttpQueryInfoA(r, HTTP_QUERY_FLAG_REQUEST_HEADERS | HTTP_QUERY_CUSTOM, strcpy(text, "X-Client"), &len, NULL) ||
        strcmp(text, "inetwin") != 0)
        return fail("request header");
    WCHAR wide[64];
    len = sizeof wide;
    BOOL ok = HttpQueryInfoW(r, HTTP_QUERY_CONTENT_TYPE, wide, &len, NULL);
    if (!ok || len != 20 || wide[0] != 't' || wide[9] != 'n' || wide[10] != 0) {
        printf("NET2 got %d, %lu bytes:", ok, (unsigned long)len);
        for (int i = 0; i < 11; i++)
            printf(" %04X", wide[i]);
        printf("\n");
        return fail("content-type W");
    }
    if (read_all(r, text, sizeof text) != 15 || strcmp(text, "Hello, WinINet!") != 0)
        return fail("chunked body");
    InternetCloseHandle(r);

    /* a redirect followed: */
    r = HttpOpenRequestA(con, "GET", "/moved", NULL, NULL, NULL, 0, 0);
    if (!r || !HttpSendRequestA(r, NULL, 0, NULL, 0))
        return fail("redirect send");
    len = sizeof status;
    if (!HttpQueryInfoA(r, HTTP_QUERY_STATUS_CODE | HTTP_QUERY_FLAG_NUMBER, &status, &len, NULL) || status != 200)
        return fail("redirect status");
    len = sizeof text;
    if (!InternetQueryOptionA(r, INTERNET_OPTION_URL, text, &len) || !strstr(text, "/chunked"))
        return fail("redirect url");
    if (read_all(r, text, sizeof text) != 15 || strcmp(text, "Hello, WinINet!") != 0)
        return fail("redirect body");
    InternetCloseHandle(r);

    /* and one not followed: */
    r = HttpOpenRequestA(con, "GET", "/moved", NULL, NULL, NULL, INTERNET_FLAG_NO_AUTO_REDIRECT, 0);
    if (!r || !HttpSendRequestA(r, NULL, 0, NULL, 0))
        return fail("no-redirect send");
    len = sizeof status;
    if (!HttpQueryInfoA(r, HTTP_QUERY_STATUS_CODE | HTTP_QUERY_FLAG_NUMBER, &status, &len, NULL) || status != 302)
        return fail("no-redirect status");
    len = sizeof text;
    if (!HttpQueryInfoA(r, HTTP_QUERY_LOCATION, text, &len, NULL) || strcmp(text, "/chunked") != 0)
        return fail("location");
    InternetCloseHandle(r);

    /* a POST written in pieces: */
    r = HttpOpenRequestA(con, "POST", "/echo", NULL, NULL, NULL, 0, 0);
    if (!r)
        return fail("post open");
    INTERNET_BUFFERSA in;
    memset(&in, 0, sizeof in);
    in.dwStructSize = sizeof in;
    in.dwBufferTotal = 10;
    if (!HttpSendRequestExA(r, &in, NULL, 0, 0))
        return fail("HttpSendRequestEx");
    DWORD wrote = 0;
    if (!InternetWriteFile(r, "01234", 5, &wrote) || wrote != 5 || !InternetWriteFile(r, "56789", 5, &wrote))
        return fail("InternetWriteFile");
    if (!HttpEndRequestA(r, NULL, 0, 0))
        return fail("HttpEndRequest");
    len = sizeof status;
    if (!HttpQueryInfoA(r, HTTP_QUERY_STATUS_CODE | HTTP_QUERY_FLAG_NUMBER, &status, &len, NULL) || status != 200)
        return fail("post status");
    DWORD avail = 0;
    if (!InternetQueryDataAvailable(r, &avail, 0, 0) || avail == 0)
        return fail("InternetQueryDataAvailable");
    if (read_all(r, text, sizeof text) != 10 || strcmp(text, "0123456789") != 0)
        return fail("post echo");
    InternetCloseHandle(r);
    InternetCloseHandle(con);

    /* a URL in one call: */
    r = InternetOpenUrlA(net, "http://127.0.0.1:18080/chunked", NULL, 0, INTERNET_FLAG_RELOAD, 0);
    if (!r)
        return fail("InternetOpenUrl");
    if (read_all(r, text, sizeof text) != 15 || strcmp(text, "Hello, WinINet!") != 0)
        return fail("open url body");
    InternetCloseHandle(r);
    if (InternetOpenUrlA(net, "gopher://127.0.0.1/", NULL, 0, 0, 0) ||
        GetLastError() != ERROR_INTERNET_UNRECOGNIZED_SCHEME)
        return fail("open url scheme");

    /* URLs: cracked, made again: */
    const char *url = "https://user:pw@example.com:8443/a/b.html?q=1#top";
    char host[64], path[64], extra[64], user[16], pass[16];
    URL_COMPONENTSA uc;
    memset(&uc, 0, sizeof uc);
    uc.dwStructSize = sizeof uc;
    uc.lpszHostName = host, uc.dwHostNameLength = sizeof host;
    uc.lpszUrlPath = path, uc.dwUrlPathLength = sizeof path;
    uc.lpszExtraInfo = extra, uc.dwExtraInfoLength = sizeof extra;
    uc.lpszUserName = user, uc.dwUserNameLength = sizeof user;
    uc.lpszPassword = pass, uc.dwPasswordLength = sizeof pass;
    uc.dwSchemeLength = 1; /* pointed to in the URL */
    if (!InternetCrackUrlA(url, 0, 0, &uc))
        return fail("InternetCrackUrl");
    if (uc.nScheme != INTERNET_SCHEME_HTTPS || uc.nPort != 8443 || strcmp(host, "example.com") != 0 ||
        strcmp(path, "/a/b.html") != 0 || strcmp(extra, "?q=1#top") != 0 || strcmp(user, "user") != 0 ||
        strcmp(pass, "pw") != 0 || uc.lpszScheme != url || uc.dwSchemeLength != 5)
        return fail("cracked parts");
    char made[256];
    len = sizeof made;
    if (!InternetCreateUrlA(&uc, 0, made, &len) || strcmp(made, url) != 0 || len != strlen(url))
        return fail("InternetCreateUrl");
    WCHAR wurl[] = L"http://example.com/x/../y";
    WCHAR wpath[32];
    URL_COMPONENTSW wc;
    memset(&wc, 0, sizeof wc);
    wc.dwStructSize = sizeof wc;
    wc.lpszUrlPath = wpath, wc.dwUrlPathLength = 32;
    wc.dwHostNameLength = 1;
    if (!InternetCrackUrlW(wurl, 0, 0, &wc) || wc.nPort != 80 || wc.dwHostNameLength != 11 || wpath[0] != '/' ||
        wpath[1] != 'x')
        return fail("InternetCrackUrlW");
    len = sizeof made;
    if (!InternetCanonicalizeUrlA("http://example.com/x/../y z", made, &len, 0) ||
        strcmp(made, "http://example.com/y%20z") != 0)
        return fail("InternetCanonicalizeUrl");
    len = sizeof made;
    if (!InternetCombineUrlA("http://example.com/a/b.html", "../c.html", made, &len, 0) ||
        strcmp(made, "http://example.com/c.html") != 0)
        return fail("InternetCombineUrl");

    /* the connection's state: LAN exactly when it says connected: */
    DWORD flags = 0;
    BOOL on = InternetGetConnectedState(&flags, 0);
    if (!(flags & INTERNET_CONNECTION_CONFIGURED) || (on != 0) != ((flags & INTERNET_CONNECTION_LAN) != 0))
        return fail("InternetGetConnectedState");

    /* cookies: */
    if (!InternetSetCookieA("http://example.com/", "k", "v") || (len = sizeof made, !InternetGetCookieA("http://example.com/p", NULL, made, &len)) ||
        strcmp(made, "k=v") != 0)
        return fail("cookies");
    len = sizeof made;
    if (InternetGetCookieA("http://other.org/", NULL, made, &len) || GetLastError() != ERROR_NO_MORE_ITEMS)
        return fail("no cookies");

    InternetCloseHandle(net);
    return NULL;
}

static const struct wt_case cases[] = {CASE(http)};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    return wt_main("WININET", cases, COUNT(cases));
}
