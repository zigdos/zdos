/* _ssl on Mbed TLS */
#define PY_SSIZE_T_CLEAN
#define MBEDTLS_ALLOW_PRIVATE_ACCESS
#include <Python.h>
#include <arpa/inet.h>
#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <time.h>
#include <mbedtls/asn1.h>
#include <mbedtls/base64.h>
#include <mbedtls/error.h>
#include <mbedtls/pem.h>
#include <mbedtls/pk.h>
#include <mbedtls/ssl.h>
#include <mbedtls/ssl_ciphersuites.h>
#include <mbedtls/x509_crt.h>
#include <psa/crypto.h>

/* The system's certificates (C:\CONF\CACERT.PEM): */
#ifndef ZDOS_SSL_CAFILE
#define ZDOS_SSL_CAFILE "/C:/CONF/CACERT.PEM"
#endif
#ifndef ZDOS_SSL_CAPATH
#define ZDOS_SSL_CAPATH ""
#endif

#ifndef MSG_NOSIGNAL
#define MSG_NOSIGNAL 0
#endif

/* CONSTANTS */

/* ssl.py's numbers, OpenSSL's values: */
enum {
    E_NONE, E_SSL, E_WANT_READ, E_WANT_WRITE, E_WANT_X509_LOOKUP,
    E_SYSCALL, E_ZERO_RETURN, E_WANT_CONNECT, E_EOF, E_NO_SOCKET,
    E_INVALID
};
enum {
    P_SSL3 = 1, P_TLS = 2, P_TLS1 = 3, P_TLS1_1 = 4, P_TLS1_2 = 5,
    P_TLS_CLIENT = 0x10, P_TLS_SERVER = 0x11
};
enum {
    V_MIN = -2, V_MAX = -1, V_SSL3 = 0x300, V_TLS1 = 0x301,
    V_TLS1_1 = 0x302, V_TLS1_2 = 0x303, V_TLS1_3 = 0x304
};
enum { CERT_NONE, CERT_OPTIONAL, CERT_REQUIRED };
enum { ENC_PEM = 1, ENC_DER = 2 };

#define OP_LEGACY_SERVER_CONNECT 0x4ULL
#define OP_ENABLE_KTLS 0x8ULL
#define OP_IGNORE_UNEXPECTED_EOF 0x80ULL
#define OP_NO_TICKET 0x4000ULL
#define OP_NO_COMPRESSION 0x20000ULL
#define OP_ENABLE_MIDDLEBOX_COMPAT 0x100000ULL
#define OP_CIPHER_SERVER_PREFERENCE 0x400000ULL
#define OP_NO_SSLv3 0x2000000ULL
#define OP_NO_TLSv1 0x4000000ULL
#define OP_NO_TLSv1_2 0x8000000ULL
#define OP_NO_TLSv1_1 0x10000000ULL
#define OP_NO_TLSv1_3 0x20000000ULL
#define OP_NO_RENEGOTIATION 0x40000000ULL
#define OP_ALL 0x80000050ULL
#define OP_NO_VERSIONS (OP_NO_SSLv3 | OP_NO_TLSv1 | OP_NO_TLSv1_1 | \
                        OP_NO_TLSv1_2 | OP_NO_TLSv1_3)

#define VF_CRL_CHECK 0x4
#define VF_CRL_CHECK_ALL 0x8
#define VF_X509_STRICT 0x20
#define VF_ALLOW_PROXY_CERTS 0x40
#define VF_TRUSTED_FIRST 0x8000
#define VF_PARTIAL_CHAIN 0x80000

#define HF_ALWAYS_CHECK_SUBJECT 0x1
#define HF_NO_WILDCARDS 0x2
#define HF_NO_PARTIAL_WILDCARDS 0x4
#define HF_MULTI_LABEL_WILDCARDS 0x8
#define HF_SINGLE_LABEL_SUBDOMAINS 0x10
#define HF_NEVER_CHECK_SUBJECT 0x20

#define DEFAULT_CIPHERS "@SECLEVEL=2:ECDH+AESGCM:ECDH+CHACHA20:ECDH+AES:" \
                        "DHE+AES:!aNULL:!eNULL:!aDSS:!SHA1:!AESCCM"

/* A socket's errno, kept for after the call (net_sockets.h's): */
#define ERR_IO (-0x004C)
/* handshake(): a Python exception is set: */
#define ERR_PY 1

#define MAX_CHAIN 16
#define PASSWORD_MAX 1024

static PyObject *SSLError, *CertError, *ZeroError, *WantReadError,
    *WantWriteError, *SyscallError, *EOFError_;

/* OBJECTS */

typedef struct keypair {
    mbedtls_x509_crt crt;
    mbedtls_pk_context pk;
    /* The newest of its key type: */
    int active;
    struct keypair *next;
} keypair;

typedef struct {
    PyObject_HEAD
    int protocol;
    int verify_mode;
    int check_hostname;
    unsigned long verify_flags;
    int host_flags;
    uint64_t options;
    int min_version, max_version;
    int post_handshake_auth;
    int num_tickets;
    mbedtls_x509_crt ca;
    /* capath folders, read at the first connection as OpenSSL does: */
    PyObject *capaths;
    /* The newest first; older ones stay for open connections: */
    keypair *own;
    int *suites;
    uint16_t group;
    unsigned char *alpn;
    Py_ssize_t alpn_len;
    PyObject *sni_cb, *msg_cb, *keylog;
    PyObject *keylog_path;
    long connects, connects_good, accepts, accepts_good;
} CtxObject;

typedef struct {
    PyObject_HEAD
    unsigned char *buf;
    size_t start, len, cap;
    int eof;
} BioObject;

typedef struct {
    PyObject_HEAD
    mbedtls_ssl_session s;
    PyObject *ctx;
} SessObject;

typedef struct {
    PyObject_HEAD
    mbedtls_x509_crt crt;
} CertObject;

typedef struct {
    PyObject_HEAD
    mbedtls_ssl_context ssl;
    mbedtls_ssl_config conf;
    CtxObject *ctx;
    /* The context whose certificates conf points at: */
    CtxObject *conf_ctx;
    PyObject *sock_ref, *owner_ref;
    BioObject *in, *out;
    PyObject *server_hostname;
    PyObject *session_obj;
    int server_side;
    int verify_mode, check_hostname, host_flags;
    uint64_t options;
    unsigned char ip[16];
    int ip_len;
    int fd;
    double timeout;
    long long deadline;
    int timed_out, io_errno;
    /* The socket or a MemoryBIO had nothing (not Mbed TLS itself): */
    int io_want;
    int hs_started, handshake_done, close_sent, peer_closed;
    int in_sni, verify_called, rejected;
    int session_set;
    unsigned char set_id[32];
    size_t set_id_len;
    unsigned char *chain[MAX_CHAIN];
    size_t chain_len[MAX_CHAIN];
    int chain_n;
    int *suites;
    const char **alpn_list;
    char *alpn_buf;
    uint16_t groups[2];
} ConnObject;

static PyTypeObject CtxType, ConnType, BioType, SessType, CertType;

static int no_delete(PyObject *v) {
    if (v == NULL) {
        PyErr_SetString(PyExc_AttributeError, "attribute cannot be deleted");
        return 1;
    }
    return 0;
}

static int no_keywords(const char *f, PyObject *kw) {
    if (kw != NULL && PyDict_GET_SIZE(kw) != 0) {
        PyErr_Format(PyExc_TypeError, "%s() takes no keyword arguments", f);
        return 0;
    }
    return 1;
}

/* ERRORS */

/* type(code, "[lib: reason] text") with .library and .reason: */
static PyObject *new_error(PyObject *type, int code, const char *lib,
                           const char *reason, const char *text) {
    PyObject *msg;
    if (lib != NULL && reason != NULL) {
        msg = PyUnicode_FromFormat("[%s: %s] %s", lib, reason, text);
    } else if (lib != NULL) {
        msg = PyUnicode_FromFormat("[%s] %s", lib, text);
    } else {
        msg = PyUnicode_FromString(text);
    }
    if (msg == NULL) {
        return NULL;
    }
    PyObject *exc = PyObject_CallFunction(type, "iO", code, msg);
    Py_DECREF(msg);
    if (exc == NULL) {
        return NULL;
    }
    PyObject *l = lib ? PyUnicode_FromString(lib) : Py_NewRef(Py_None);
    PyObject *r = reason ? PyUnicode_FromString(reason) : Py_NewRef(Py_None);
    if (l == NULL || r == NULL || PyObject_SetAttrString(exc, "library", l) < 0 ||
        PyObject_SetAttrString(exc, "reason", r) < 0) {
        Py_XDECREF(l);
        Py_XDECREF(r);
        Py_DECREF(exc);
        return NULL;
    }
    Py_DECREF(l);
    Py_DECREF(r);
    return exc;
}

static PyObject *raise_error(PyObject *type, int code, const char *lib,
                             const char *reason, const char *text) {
    PyObject *exc = new_error(type, code, lib, reason, text);
    if (exc != NULL) {
        PyErr_SetObject((PyObject *)Py_TYPE(exc), exc);
        Py_DECREF(exc);
    }
    return NULL;
}

static const struct {
    int alert;
    const char *reason;
} alerts[] = {
    {10, "SSLV3_ALERT_UNEXPECTED_MESSAGE"},
    {20, "SSLV3_ALERT_BAD_RECORD_MAC"},
    {22, "TLSV1_ALERT_RECORD_OVERFLOW"},
    {40, "SSLV3_ALERT_HANDSHAKE_FAILURE"},
    {42, "SSLV3_ALERT_BAD_CERTIFICATE"},
    {43, "SSLV3_ALERT_UNSUPPORTED_CERTIFICATE"},
    {44, "SSLV3_ALERT_CERTIFICATE_REVOKED"},
    {45, "SSLV3_ALERT_CERTIFICATE_EXPIRED"},
    {46, "SSLV3_ALERT_CERTIFICATE_UNKNOWN"},
    {47, "SSLV3_ALERT_ILLEGAL_PARAMETER"},
    {48, "TLSV1_ALERT_UNKNOWN_CA"},
    {49, "TLSV1_ALERT_ACCESS_DENIED"},
    {50, "TLSV1_ALERT_DECODE_ERROR"},
    {51, "TLSV1_ALERT_DECRYPT_ERROR"},
    {70, "TLSV1_ALERT_PROTOCOL_VERSION"},
    {71, "TLSV1_ALERT_INSUFFICIENT_SECURITY"},
    {80, "TLSV1_ALERT_INTERNAL_ERROR"},
    {86, "TLSV1_ALERT_INAPPROPRIATE_FALLBACK"},
    {90, "TLSV1_ALERT_USER_CANCELLED"},
    {109, "TLSV13_ALERT_MISSING_EXTENSION"},
    {110, "TLSV1_ALERT_UNSUPPORTED_EXTENSION"},
    {112, "TLSV1_UNRECOGNIZED_NAME"},
    {116, "TLSV13_ALERT_CERTIFICATE_REQUIRED"},
    {120, "TLSV1_ALERT_NO_APPLICATION_PROTOCOL"},
};

static const struct {
    int code;
    const char *reason;
} reasons[] = {
    {MBEDTLS_ERR_SSL_BAD_PROTOCOL_VERSION, "UNSUPPORTED_PROTOCOL"},
    {MBEDTLS_ERR_SSL_HANDSHAKE_FAILURE, "HANDSHAKE_FAILURE"},
    {MBEDTLS_ERR_SSL_NO_APPLICATION_PROTOCOL, "NO_APPLICATION_PROTOCOL"},
    {MBEDTLS_ERR_SSL_INVALID_RECORD, "WRONG_VERSION_NUMBER"},
    {MBEDTLS_ERR_SSL_INVALID_MAC, "DECRYPTION_FAILED_OR_BAD_RECORD_MAC"},
    {MBEDTLS_ERR_SSL_DECODE_ERROR, "DECODE_ERROR"},
    {MBEDTLS_ERR_SSL_UNEXPECTED_MESSAGE, "UNEXPECTED_MESSAGE"},
    {MBEDTLS_ERR_SSL_UNEXPECTED_RECORD, "UNEXPECTED_RECORD"},
    {MBEDTLS_ERR_SSL_NO_CLIENT_CERTIFICATE, "PEER_DID_NOT_RETURN_A_CERTIFICATE"},
    {MBEDTLS_ERR_SSL_UNRECOGNIZED_NAME, "UNRECOGNIZED_NAME"},
    {MBEDTLS_ERR_SSL_BAD_CERTIFICATE, "BAD_CERTIFICATE"},
    {MBEDTLS_ERR_SSL_ILLEGAL_PARAMETER, "ILLEGAL_PARAMETER"},
    {MBEDTLS_ERR_SSL_PRIVATE_KEY_REQUIRED, "NO_PRIVATE_KEY_ASSIGNED"},
    {MBEDTLS_ERR_SSL_CA_CHAIN_REQUIRED, "NO_CERTIFICATE_SET"},
    {MBEDTLS_ERR_SSL_PK_TYPE_MISMATCH, "WRONG_CERTIFICATE_TYPE"},
    {MBEDTLS_ERR_SSL_UNSUPPORTED_EXTENSION, "UNSUPPORTED_EXTENSION"},
    {MBEDTLS_ERR_SSL_BAD_CONFIG, "BAD_CONFIG"},
    {MBEDTLS_ERR_SSL_INTERNAL_ERROR, "INTERNAL_ERROR"},
    {MBEDTLS_ERR_SSL_VERSION_MISMATCH, "VERSION_MISMATCH"},
};

/* "SSLV3_ALERT_BAD_CERTIFICATE" as "sslv3 alert bad certificate": */
static void reason_text(const char *reason, char *out, size_t n) {
    size_t i;
    for (i = 0; reason[i] != '\0' && i + 1 < n; i++) {
        char ch = reason[i];
        out[i] = ch == '_' ? ' ' : (char)(ch >= 'A' && ch <= 'Z' ? ch + 32 : ch);
    }
    out[i] = '\0';
}

/* OpenSSL's code and text for Mbed TLS's verification flags: */
static int verify_code(ConnObject *c, uint32_t flags, char *msg, size_t n) {
    const mbedtls_x509_crt *peer = mbedtls_ssl_get_peer_cert(&c->ssl);
    if (c->rejected) {
        snprintf(msg, n, "certificate rejected");
        return 28;
    }
    if (flags & MBEDTLS_X509_BADCERT_NOT_TRUSTED) {
        const mbedtls_x509_crt *top = peer;
        while (top != NULL && top->next != NULL && top->next->raw.len) {
            top = top->next;
        }
        int self_signed = top != NULL && top->subject_raw.len == top->issuer_raw.len &&
                          memcmp(top->subject_raw.p, top->issuer_raw.p, top->subject_raw.len) == 0;
        if (self_signed && top == peer) {
            snprintf(msg, n, "self-signed certificate");
            return 18;
        }
        if (self_signed) {
            snprintf(msg, n, "self-signed certificate in certificate chain");
            return 19;
        }
        snprintf(msg, n, "unable to get local issuer certificate");
        return 20;
    }
    if (flags & MBEDTLS_X509_BADCERT_EXPIRED) {
        snprintf(msg, n, "certificate has expired");
        return 10;
    }
    if (flags & MBEDTLS_X509_BADCERT_FUTURE) {
        snprintf(msg, n, "certificate is not yet valid");
        return 9;
    }
    if (flags & MBEDTLS_X509_BADCERT_REVOKED) {
        snprintf(msg, n, "certificate revoked");
        return 23;
    }
    if (flags & (MBEDTLS_X509_BADCERT_KEY_USAGE | MBEDTLS_X509_BADCERT_EXT_KEY_USAGE |
                 MBEDTLS_X509_BADCERT_NS_CERT_TYPE)) {
        snprintf(msg, n, "unsupported certificate purpose");
        return 26;
    }
    if (flags & (MBEDTLS_X509_BADCERT_BAD_MD | MBEDTLS_X509_BADCERT_BAD_PK)) {
        snprintf(msg, n, "certificate signature algorithm too weak");
        return 68;
    }
    if (flags & MBEDTLS_X509_BADCERT_BAD_KEY) {
        snprintf(msg, n, "CA certificate key too weak");
        return 66;
    }
    if (flags & MBEDTLS_X509_BADCERT_CN_MISMATCH) {
        const char *h = c->server_hostname != Py_None ? PyUnicode_AsUTF8(c->server_hostname) : "";
        if (c->ip_len) {
            snprintf(msg, n, "IP address mismatch, certificate is not valid for '%s'.", h);
            return 64;
        }
        snprintf(msg, n, "Hostname mismatch, certificate is not valid for '%s'.", h);
        return 62;
    }
    if (flags & MBEDTLS_X509_BADCERT_MISSING) {
        snprintf(msg, n, "peer did not return a certificate");
        return 50;
    }
    mbedtls_x509_crt_verify_info(msg, n, "", flags);
    size_t l = strlen(msg);
    while (l > 0 && msg[l - 1] == '\n') {
        msg[--l] = '\0';
    }
    return 1;
}

static PyObject *raise_verify(ConnObject *c, uint32_t flags) {
    char msg[256], text[300];
    int code = verify_code(c, flags, msg, sizeof(msg));
    snprintf(text, sizeof(text), "certificate verify failed: %s", msg);
    PyObject *exc = new_error(CertError, E_SSL, "SSL", "CERTIFICATE_VERIFY_FAILED", text);
    if (exc == NULL) {
        return NULL;
    }
    PyObject *vc = PyLong_FromLong(code);
    PyObject *vm = PyUnicode_FromString(msg);
    if (vc != NULL && vm != NULL && PyObject_SetAttrString(exc, "verify_code", vc) == 0 &&
        PyObject_SetAttrString(exc, "verify_message", vm) == 0) {
        PyErr_SetObject((PyObject *)Py_TYPE(exc), exc);
    }
    Py_XDECREF(vc);
    Py_XDECREF(vm);
    Py_DECREF(exc);
    return NULL;
}

/* An error of Mbed TLS (ret < 0) as SSLError: */
static PyObject *raise_mbed(ConnObject *c, int ret) {
    char text[200];
    if (ret == MBEDTLS_ERR_SSL_FATAL_ALERT_MESSAGE && c != NULL) {
        int a = mbedtls_ssl_get_fatal_alert(&c->ssl);
        for (size_t i = 0; i < sizeof(alerts) / sizeof(alerts[0]); i++) {
            if (alerts[i].alert == a) {
                reason_text(alerts[i].reason, text, sizeof(text));
                return raise_error(SSLError, E_SSL, "SSL", alerts[i].reason, text);
            }
        }
        snprintf(text, sizeof(text), "tlsv1 alert %d", a);
        return raise_error(SSLError, E_SSL, "SSL", "TLSV1_ALERT", text);
    }
    if (ret == MBEDTLS_ERR_SSL_HANDSHAKE_FAILURE && c != NULL && c->server_side) {
        return raise_error(SSLError, E_SSL, "SSL", "NO_SHARED_CIPHER", "no shared cipher");
    }
    /* The server's: only the SNI callback refuses names: */
    if (ret == MBEDTLS_ERR_SSL_UNRECOGNIZED_NAME && c != NULL && c->server_side) {
        return raise_error(SSLError, E_SSL, "SSL", "CALLBACK_FAILED", "callback failed");
    }
    for (size_t i = 0; i < sizeof(reasons) / sizeof(reasons[0]); i++) {
        if (reasons[i].code == ret) {
            reason_text(reasons[i].reason, text, sizeof(text));
            return raise_error(SSLError, E_SSL, "SSL", reasons[i].reason, text);
        }
    }
    mbedtls_strerror(ret, text, sizeof(text));
    return raise_error(SSLError, E_SSL, "SSL", NULL, text);
}

/* After a failed handshake, read, write or shutdown: */
static PyObject *raise_io(ConnObject *c, int ret, const char *op) {
    if (ret == ERR_PY) {
        return NULL;
    }
    if (c->timed_out) {
        return PyErr_Format(PyExc_TimeoutError, "The %s operation timed out", op);
    }
    switch (ret) {
    case ERR_IO:
        errno = c->io_errno;
        return PyErr_SetFromErrno(PyExc_OSError);
    case MBEDTLS_ERR_SSL_WANT_READ:
        return raise_error(WantReadError, E_WANT_READ, NULL, NULL,
                           "The operation did not complete (read)");
    case MBEDTLS_ERR_SSL_WANT_WRITE:
        return raise_error(WantWriteError, E_WANT_WRITE, NULL, NULL,
                           "The operation did not complete (write)");
    case 0:
    case MBEDTLS_ERR_SSL_CONN_EOF:
        return raise_error(EOFError_, E_EOF, "SSL", "UNEXPECTED_EOF_WHILE_READING",
                           "EOF occurred in violation of protocol");
    case MBEDTLS_ERR_SSL_PEER_CLOSE_NOTIFY:
        return raise_error(ZeroError, E_ZERO_RETURN, NULL, NULL,
                           "TLS/SSL connection has been closed (EOF)");
    case MBEDTLS_ERR_X509_CERT_VERIFY_FAILED:
        return raise_verify(c, mbedtls_ssl_get_verify_result(&c->ssl));
    }
    return raise_mbed(c, ret);
}

/* FILES AND CERTIFICATES */

/* A whole file, NUL-terminated; NULL with OSError: */
static unsigned char *read_file(PyObject *path, size_t *len) {
    PyObject *b = NULL;
    if (!PyUnicode_FSConverter(path, &b)) {
        return NULL;
    }
    FILE *f = fopen(PyBytes_AS_STRING(b), "rb");
    if (f == NULL) {
        PyErr_SetFromErrnoWithFilenameObject(PyExc_OSError, path);
        Py_DECREF(b);
        return NULL;
    }
    Py_DECREF(b);
    size_t cap = 65536, n = 0;
    unsigned char *buf = PyMem_Malloc(cap + 1);
    while (buf != NULL) {
        size_t got = fread(buf + n, 1, cap - n, f);
        n += got;
        if (got == 0) {
            break;
        }
        if (n == cap) {
            cap *= 2;
            unsigned char *nb = PyMem_Realloc(buf, cap + 1);
            if (nb == NULL) {
                PyMem_Free(buf);
                buf = NULL;
            }
            buf = nb;
        }
    }
    int failed = ferror(f);
    fclose(f);
    if (buf == NULL) {
        PyErr_NoMemory();
        return NULL;
    }
    if (failed) {
        PyMem_Free(buf);
        PyErr_SetFromErrnoWithFilenameObject(PyExc_OSError, path);
        return NULL;
    }
    buf[n] = '\0';
    *len = n;
    return buf;
}

static int chain_has(const mbedtls_x509_crt *chain, const unsigned char *der, size_t len) {
    for (const mbedtls_x509_crt *c = chain; c != NULL && c->raw.len; c = c->next) {
        if (c->raw.len == len && memcmp(c->raw.p, der, len) == 0) {
            return 1;
        }
    }
    return 0;
}

/* A CA to OpenSSL: by basicConstraints, else a self-signed X.509 v1
   or a keyCertSign key: */
static int is_ca(const mbedtls_x509_crt *c) {
    if (mbedtls_x509_crt_has_ext_type(c, MBEDTLS_X509_EXT_BASIC_CONSTRAINTS)) {
        return c->ca_istrue;
    }
    if (mbedtls_x509_crt_has_ext_type(c, MBEDTLS_X509_EXT_KEY_USAGE)) {
        return (c->key_usage & MBEDTLS_X509_KU_KEY_CERT_SIGN) != 0;
    }
    return c->version == 1 && c->subject_raw.len == c->issuer_raw.len &&
           memcmp(c->subject_raw.p, c->issuer_raw.p, c->subject_raw.len) == 0;
}

static int chain_count(const mbedtls_x509_crt *chain, int ca_only) {
    int n = 0;
    for (const mbedtls_x509_crt *c = chain; c != NULL && c->raw.len; c = c->next) {
        if (!ca_only || is_ca(c)) {
            n++;
        }
    }
    return n;
}

/* One DER certificate into chain unless there (dedup); 1 added: */
static int chain_add(mbedtls_x509_crt *chain, const unsigned char *der, size_t len,
                     int dedup, int *err) {
    if (dedup && chain_has(chain, der, len)) {
        return 0;
    }
    int ret = mbedtls_x509_crt_parse_der(chain, der, len);
    if (ret != 0) {
        *err = ret;
        return 0;
    }
    return 1;
}

/* The certificates of a PEM text (NUL-terminated); found counts all
   of them, *err the last failure: */
static int add_pem(mbedtls_x509_crt *chain, const unsigned char *text, int dedup,
                   int *found, int *err) {
    const unsigned char *p = text;
    int added = 0;
    for (;;) {
        mbedtls_pem_context pem;
        size_t used = 0, dlen;
        mbedtls_pem_init(&pem);
        int ret = mbedtls_pem_read_buffer(&pem, "-----BEGIN CERTIFICATE-----",
                                          "-----END CERTIFICATE-----", p, NULL, 0, &used);
        if (ret == MBEDTLS_ERR_PEM_NO_HEADER_FOOTER_PRESENT) {
            mbedtls_pem_free(&pem);
            break;
        }
        (*found)++;
        if (ret != 0) {
            *err = ret;
            mbedtls_pem_free(&pem);
            /* Past this header: */
            const char *h = strstr((const char *)p, "-----BEGIN CERTIFICATE-----");
            if (h == NULL) {
                break;
            }
            p = (const unsigned char *)h + 27;
            continue;
        }
        const unsigned char *der = mbedtls_pem_get_buffer(&pem, &dlen);
        added += chain_add(chain, der, dlen, dedup, err);
        mbedtls_pem_free(&pem);
        p += used;
    }
    return added;
}

/* Concatenated DER certificates; -1 for a broken one: */
static int add_der(mbedtls_x509_crt *chain, const unsigned char *data, size_t len, int *err) {
    const unsigned char *p = data, *end = data + len;
    int added = 0;
    if (len == 0) {
        return -1;
    }
    while (p < end) {
        unsigned char *q = (unsigned char *)p;
        size_t l;
        if (mbedtls_asn1_get_tag(&q, end, &l, MBEDTLS_ASN1_CONSTRUCTED | MBEDTLS_ASN1_SEQUENCE) != 0) {
            return -1;
        }
        size_t total = (size_t)(q - p) + l;
        added += chain_add(chain, p, total, 1, err);
        p += total;
    }
    return added;
}

static const char months[12][4] = {"Jan", "Feb", "Mar", "Apr", "May", "Jun",
                                   "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};

/* "Jan  5 09:34:43 2018 GMT": */
static PyObject *cert_time(const mbedtls_x509_time *t) {
    int m = t->mon >= 1 && t->mon <= 12 ? t->mon - 1 : 0;
    char buf[40];
    snprintf(buf, sizeof(buf), "%s %2d %02d:%02d:%02d %d GMT", months[m], t->day, t->hour,
             t->min, t->sec, t->year);
    return PyUnicode_FromString(buf);
}

/* "1.3.6.1.5.5.7.3.1" from the bytes of an OID: */
static void oid_dotted(const unsigned char *p, size_t len, char *out, size_t n) {
    size_t o = 0;
    unsigned long v = 0;
    int first = 1;
    out[0] = '\0';
    for (size_t i = 0; i < len; i++) {
        v = (v << 7) | (p[i] & 0x7F);
        if (p[i] & 0x80) {
            continue;
        }
        int w;
        if (first) {
            unsigned long a = v < 80 ? v / 40 : 2;
            w = snprintf(out + o, n - o, "%lu.%lu", a, v - a * 40);
            first = 0;
        } else {
            w = snprintf(out + o, n - o, ".%lu", v);
        }
        if (w < 0 || (size_t)w >= n - o) {
            break;
        }
        o += (size_t)w;
        v = 0;
    }
}

static const struct oidname {
    const char *oid;
    int nid;
    const char *sn, *ln;
} oids[] = {
    {"2.5.4.3", 13, "CN", "commonName"},
    {"2.5.4.4", 100, "SN", "surname"},
    {"2.5.4.5", 105, "serialNumber", "serialNumber"},
    {"2.5.4.6", 14, "C", "countryName"},
    {"2.5.4.7", 15, "L", "localityName"},
    {"2.5.4.8", 16, "ST", "stateOrProvinceName"},
    {"2.5.4.9", 660, "street", "streetAddress"},
    {"2.5.4.10", 17, "O", "organizationName"},
    {"2.5.4.11", 18, "OU", "organizationalUnitName"},
    {"2.5.4.12", 106, "title", "title"},
    {"2.5.4.13", 107, "description", "description"},
    {"2.5.4.15", 860, "businessCategory", "businessCategory"},
    {"2.5.4.17", 661, "postalCode", "postalCode"},
    {"2.5.4.41", 173, "name", "name"},
    {"2.5.4.42", 99, "GN", "givenName"},
    {"2.5.4.43", 101, "initials", "initials"},
    {"2.5.4.44", 509, "generationQualifier", "generationQualifier"},
    {"2.5.4.46", 174, "dnQualifier", "dnQualifier"},
    {"2.5.4.65", 510, "pseudonym", "pseudonym"},
    {"2.5.4.97", 1319, "organizationIdentifier", "organizationIdentifier"},
    {"1.2.840.113549.1.9.1", 48, "emailAddress", "emailAddress"},
    {"0.9.2342.19200300.100.1.1", 458, "UID", "userId"},
    {"0.9.2342.19200300.100.1.25", 391, "DC", "domainComponent"},
    {"1.3.6.1.4.1.311.60.2.1.1", 956, "jurisdictionL", "jurisdictionLocalityName"},
    {"1.3.6.1.4.1.311.60.2.1.2", 957, "jurisdictionST", "jurisdictionStateOrProvinceName"},
    {"1.3.6.1.4.1.311.60.2.1.3", 955, "jurisdictionC", "jurisdictionCountryName"},
    {"1.3.6.1.5.5.7.3.1", 129, "serverAuth", "TLS Web Server Authentication"},
    {"1.3.6.1.5.5.7.3.2", 130, "clientAuth", "TLS Web Client Authentication"},
    {"1.3.6.1.5.5.7.3.3", 131, "codeSigning", "Code Signing"},
    {"1.3.6.1.5.5.7.3.4", 132, "emailProtection", "E-mail Protection"},
    {"1.3.6.1.5.5.7.3.8", 133, "timeStamping", "Time Stamping"},
    {"1.3.6.1.5.5.7.3.9", 180, "OCSPSigning", "OCSP Signing"},
    {"2.5.29.37.0", 910, "anyExtendedKeyUsage", "Any Extended Key Usage"},
    {"1.3.6.1.5.5.7.48.1", 178, "OCSP", "OCSP"},
    {"1.3.6.1.5.5.7.48.2", 179, "caIssuers", "CA Issuers"},
    {"1.3.6.1.5.5.7.1.1", 177, "authorityInfoAccess", "Authority Information Access"},
    {"2.5.29.17", 85, "subjectAltName", "X509v3 Subject Alternative Name"},
    {"2.5.29.19", 87, "basicConstraints", "X509v3 Basic Constraints"},
    {"2.5.29.31", 103, "crlDistributionPoints", "X509v3 CRL Distribution Points"},
    {"1.2.840.113549.1.1.1", 6, "rsaEncryption", "rsaEncryption"},
    {"1.2.840.10045.2.1", 408, "id-ecPublicKey", "id-ecPublicKey"},
    {"2.16.840.1.101.3.4.2.1", 672, "SHA256", "sha256"},
};

static PyObject *oid_name(const mbedtls_asn1_buf *oid) {
    char d[128];
    oid_dotted(oid->p, oid->len, d, sizeof(d));
    for (size_t i = 0; i < sizeof(oids) / sizeof(oids[0]); i++) {
        if (strcmp(oids[i].oid, d) == 0) {
            return PyUnicode_FromString(oids[i].ln);
        }
    }
    return PyUnicode_FromString(d);
}

static PyObject *asn1_string(const mbedtls_asn1_buf *v) {
    const char *s = (const char *)v->p;
    Py_ssize_t n = (Py_ssize_t)v->len;
    int bo = 1;
    switch (v->tag) {
    case MBEDTLS_ASN1_BMP_STRING:
        return PyUnicode_DecodeUTF16(s, n, "replace", &bo);
    case MBEDTLS_ASN1_UNIVERSAL_STRING:
        return PyUnicode_DecodeUTF32(s, n, "replace", &bo);
    case MBEDTLS_ASN1_T61_STRING:
        return PyUnicode_DecodeLatin1(s, n, NULL);
    }
    return PyUnicode_DecodeUTF8(s, n, "replace");
}

/* ((('countryName', 'XY'),), (('commonName', 'localhost'),)): */
static PyObject *name_tuple(const mbedtls_x509_name *name) {
    PyObject *rdns = PyList_New(0), *rdn = NULL;
    if (rdns == NULL) {
        return NULL;
    }
    for (const mbedtls_x509_name *n = name; n != NULL && n->oid.p != NULL; n = n->next) {
        if (rdn == NULL && (rdn = PyList_New(0)) == NULL) {
            goto fail;
        }
        PyObject *k = oid_name(&n->oid), *v = asn1_string(&n->val);
        PyObject *pair = k && v ? PyTuple_Pack(2, k, v) : NULL;
        Py_XDECREF(k);
        Py_XDECREF(v);
        if (pair == NULL || PyList_Append(rdn, pair) < 0) {
            Py_XDECREF(pair);
            goto fail;
        }
        Py_DECREF(pair);
        if (n->next_merged) {
            continue;
        }
        PyObject *t = PyList_AsTuple(rdn);
        Py_CLEAR(rdn);
        if (t == NULL || PyList_Append(rdns, t) < 0) {
            Py_XDECREF(t);
            goto fail;
        }
        Py_DECREF(t);
    }
    if (rdn != NULL) {
        PyObject *t = PyList_AsTuple(rdn);
        Py_CLEAR(rdn);
        if (t == NULL || PyList_Append(rdns, t) < 0) {
            Py_XDECREF(t);
            goto fail;
        }
        Py_DECREF(t);
    }
    PyObject *r = PyList_AsTuple(rdns);
    Py_DECREF(rdns);
    return r;
fail:
    Py_XDECREF(rdn);
    Py_DECREF(rdns);
    return NULL;
}

static int append_pair(PyObject *list, const char *k, PyObject *v) {
    if (v == NULL) {
        return -1;
    }
    PyObject *t = Py_BuildValue("(sN)", k, v);
    if (t == NULL) {
        return -1;
    }
    int r = PyList_Append(list, t);
    Py_DECREF(t);
    return r;
}

static PyObject *ip_text(const unsigned char *p, size_t len) {
    char buf[48];
    if (len == 4) {
        snprintf(buf, sizeof(buf), "%d.%d.%d.%d", p[0], p[1], p[2], p[3]);
    } else if (len == 16) {
        size_t o = 0;
        for (int i = 0; i < 8; i++) {
            o += (size_t)snprintf(buf + o, sizeof(buf) - o, i ? ":%X" : "%X",
                                  (p[2 * i] << 8) | p[2 * i + 1]);
        }
    } else {
        snprintf(buf, sizeof(buf), "<invalid>");
    }
    return PyUnicode_FromString(buf);
}

static PyObject *san_tuple(const mbedtls_x509_crt *crt) {
    PyObject *list = PyList_New(0);
    if (list == NULL) {
        return NULL;
    }
    for (const mbedtls_x509_sequence *s = &crt->subject_alt_names; s != NULL && s->buf.p;
         s = s->next) {
        const unsigned char *p = s->buf.p;
        Py_ssize_t n = (Py_ssize_t)s->buf.len;
        int r = 0;
        char d[128];
        switch (s->buf.tag & MBEDTLS_ASN1_TAG_VALUE_MASK) {
        case MBEDTLS_X509_SAN_DNS_NAME:
            r = append_pair(list, "DNS", PyUnicode_DecodeUTF8((const char *)p, n, "replace"));
            break;
        case MBEDTLS_X509_SAN_RFC822_NAME:
            r = append_pair(list, "email", PyUnicode_DecodeUTF8((const char *)p, n, "replace"));
            break;
        case MBEDTLS_X509_SAN_UNIFORM_RESOURCE_IDENTIFIER:
            r = append_pair(list, "URI", PyUnicode_DecodeUTF8((const char *)p, n, "replace"));
            break;
        case MBEDTLS_X509_SAN_IP_ADDRESS:
            r = append_pair(list, "IP Address", ip_text(p, s->buf.len));
            break;
        case MBEDTLS_X509_SAN_REGISTERED_ID:
            oid_dotted(p, s->buf.len, d, sizeof(d));
            r = append_pair(list, "Registered ID", PyUnicode_FromString(d));
            break;
        case MBEDTLS_X509_SAN_DIRECTORY_NAME: {
            mbedtls_x509_subject_alternative_name san;
            if (mbedtls_x509_parse_subject_alt_name(&s->buf, &san) == 0) {
                r = append_pair(list, "DirName", name_tuple(&san.san.directory_name));
                mbedtls_x509_free_subject_alt_name(&san);
            } else {
                r = append_pair(list, "DirName", PyUnicode_FromString("<unsupported>"));
            }
            break;
        }
        case MBEDTLS_X509_SAN_OTHER_NAME:
            r = append_pair(list, "othername", PyUnicode_FromString("<unsupported>"));
            break;
        case MBEDTLS_X509_SAN_X400_ADDRESS_NAME:
            r = append_pair(list, "X400Name", PyUnicode_FromString("<unsupported>"));
            break;
        case MBEDTLS_X509_SAN_EDI_PARTY_NAME:
            r = append_pair(list, "EdiPartyName", PyUnicode_FromString("<unsupported>"));
            break;
        }
        if (r < 0) {
            Py_DECREF(list);
            return NULL;
        }
    }
    PyObject *t = PyList_AsTuple(list);
    Py_DECREF(list);
    return t;
}

static const unsigned char OID_AIA[] = {0x2B, 6, 1, 5, 5, 7, 1, 1};
static const unsigned char OID_CRLDP[] = {0x55, 0x1D, 0x1F};
static const unsigned char OID_OCSP[] = {0x2B, 6, 1, 5, 5, 7, 0x30, 1};
static const unsigned char OID_CAISSUERS[] = {0x2B, 6, 1, 5, 5, 7, 0x30, 2};

#define TAG_SEQ (MBEDTLS_ASN1_CONSTRUCTED | MBEDTLS_ASN1_SEQUENCE)
#define TAG_URI (MBEDTLS_ASN1_CONTEXT_SPECIFIC | 6)
#define TAG_CTX0 (MBEDTLS_ASN1_CONTEXT_SPECIFIC | MBEDTLS_ASN1_CONSTRUCTED)

static int add_uri(PyObject *list, const unsigned char *p, size_t len) {
    PyObject *s = PyUnicode_DecodeUTF8((const char *)p, (Py_ssize_t)len, "replace");
    if (s == NULL) {
        return -1;
    }
    int r = PyList_Append(list, s);
    Py_DECREF(s);
    return r;
}

/* AuthorityInfoAccess: OCSP and caIssuers URIs: */
static int parse_aia(unsigned char *p, const unsigned char *end, PyObject *ocsp, PyObject *ca) {
    size_t len;
    if (mbedtls_asn1_get_tag(&p, end, &len, TAG_SEQ) != 0) {
        return 0;
    }
    end = p + len;
    while (p < end) {
        if (mbedtls_asn1_get_tag(&p, end, &len, TAG_SEQ) != 0) {
            return 0;
        }
        const unsigned char *next = p + len;
        size_t olen;
        if (mbedtls_asn1_get_tag(&p, next, &olen, MBEDTLS_ASN1_OID) != 0) {
            return 0;
        }
        const unsigned char *oid = p;
        p += olen;
        if (mbedtls_asn1_get_tag(&p, next, &len, TAG_URI) == 0) {
            PyObject *to = NULL;
            if (olen == sizeof(OID_OCSP) && memcmp(oid, OID_OCSP, olen) == 0) {
                to = ocsp;
            } else if (olen == sizeof(OID_CAISSUERS) && memcmp(oid, OID_CAISSUERS, olen) == 0) {
                to = ca;
            }
            if (to != NULL && add_uri(to, p, len) < 0) {
                return -1;
            }
        }
        p = (unsigned char *)next;
    }
    return 0;
}

/* CRLDistributionPoints: the fullName URIs: */
static int parse_crldp(unsigned char *p, const unsigned char *end, PyObject *crl) {
    size_t len;
    if (mbedtls_asn1_get_tag(&p, end, &len, TAG_SEQ) != 0) {
        return 0;
    }
    end = p + len;
    while (p < end) {
        if (mbedtls_asn1_get_tag(&p, end, &len, TAG_SEQ) != 0) {
            return 0;
        }
        unsigned char *next = p + len, *q = p;
        if (mbedtls_asn1_get_tag(&q, next, &len, TAG_CTX0) == 0 &&
            mbedtls_asn1_get_tag(&q, next, &len, TAG_CTX0) == 0) {
            const unsigned char *names_end = q + len;
            while (q < names_end) {
                unsigned char tag = *q++;
                if (mbedtls_asn1_get_len(&q, names_end, &len) != 0) {
                    break;
                }
                if (tag == TAG_URI && add_uri(crl, q, len) < 0) {
                    return -1;
                }
                q += len;
            }
        }
        p = next;
    }
    return 0;
}

static int set_tuple(PyObject *d, const char *k, PyObject *list) {
    if (PyList_GET_SIZE(list) == 0) {
        return 0;
    }
    PyObject *t = PyList_AsTuple(list);
    int r = t ? PyDict_SetItemString(d, k, t) : -1;
    Py_XDECREF(t);
    return r;
}

static int add_extensions(PyObject *d, const mbedtls_x509_crt *crt) {
    unsigned char *p = crt->v3_ext.p;
    const unsigned char *end;
    size_t len;
    int r = 0;
    if (p == NULL) {
        return 0;
    }
    end = p + crt->v3_ext.len;
    if (mbedtls_asn1_get_tag(&p, end, &len, TAG_SEQ) != 0) {
        return 0;
    }
    end = p + len;
    PyObject *ocsp = PyList_New(0), *ca = PyList_New(0), *crl = PyList_New(0);
    if (ocsp == NULL || ca == NULL || crl == NULL) {
        r = -1;
    }
    while (r == 0 && p < end) {
        if (mbedtls_asn1_get_tag(&p, end, &len, TAG_SEQ) != 0) {
            break;
        }
        unsigned char *next = p + len;
        size_t olen;
        if (mbedtls_asn1_get_tag(&p, next, &olen, MBEDTLS_ASN1_OID) != 0) {
            break;
        }
        const unsigned char *oid = p;
        p += olen;
        if (mbedtls_asn1_get_tag(&p, next, &len, MBEDTLS_ASN1_BOOLEAN) == 0) {
            p += len;
        }
        if (mbedtls_asn1_get_tag(&p, next, &len, MBEDTLS_ASN1_OCTET_STRING) == 0) {
            if (olen == sizeof(OID_AIA) && memcmp(oid, OID_AIA, olen) == 0) {
                r = parse_aia(p, p + len, ocsp, ca);
            } else if (olen == sizeof(OID_CRLDP) && memcmp(oid, OID_CRLDP, olen) == 0) {
                r = parse_crldp(p, p + len, crl);
            }
        }
        p = next;
    }
    if (r == 0 && (set_tuple(d, "OCSP", ocsp) < 0 || set_tuple(d, "caIssuers", ca) < 0 ||
                   set_tuple(d, "crlDistributionPoints", crl) < 0)) {
        r = -1;
    }
    Py_XDECREF(ocsp);
    Py_XDECREF(ca);
    Py_XDECREF(crl);
    return r;
}

/* getpeercert()'s dictionary: */
static PyObject *cert_dict(const mbedtls_x509_crt *crt) {
    PyObject *d = PyDict_New(), *v;
    if (d == NULL) {
        return NULL;
    }
#define PUT(k, x)                                                       \
    if ((v = (x)) == NULL || PyDict_SetItemString(d, k, v) < 0) {       \
        Py_XDECREF(v);                                                  \
        Py_DECREF(d);                                                   \
        return NULL;                                                    \
    }                                                                   \
    Py_DECREF(v)
    PUT("subject", name_tuple(&crt->subject));
    PUT("issuer", name_tuple(&crt->issuer));
    PUT("version", PyLong_FromLong(crt->version));
    /* Hex digits of the serial, without DER's leading zeros: */
    char hex[2 * 64 + 3];
    size_t i = 0, o = 0;
    while (i + 1 < crt->serial.len && crt->serial.p[i] == 0) {
        i++;
    }
    for (; i < crt->serial.len && o + 3 < sizeof(hex); i++) {
        o += (size_t)snprintf(hex + o, sizeof(hex) - o, "%02X", crt->serial.p[i]);
    }
    hex[o] = '\0';
    PUT("serialNumber", PyUnicode_FromString(o ? hex : "00"));
    PUT("notBefore", cert_time(&crt->valid_from));
    PUT("notAfter", cert_time(&crt->valid_to));
    if (crt->subject_alt_names.buf.p != NULL) {
        PUT("subjectAltName", san_tuple(crt));
    }
#undef PUT
    if (add_extensions(d, crt) < 0) {
        Py_DECREF(d);
        return NULL;
    }
    return d;
}

static PyObject *cert_pem(const unsigned char *der, size_t len) {
    size_t blen = 0;
    mbedtls_base64_encode(NULL, 0, &blen, der, len);
    unsigned char *b = PyMem_Malloc(blen + 1);
    if (b == NULL) {
        return PyErr_NoMemory();
    }
    mbedtls_base64_encode(b, blen + 1, &blen, der, len);
    size_t lines = (blen + 63) / 64;
    size_t total = 28 + blen + lines + 26;
    PyObject *s = PyUnicode_New((Py_ssize_t)total, 127);
    if (s == NULL) {
        PyMem_Free(b);
        return NULL;
    }
    char *out = (char *)PyUnicode_DATA(s);
    memcpy(out, "-----BEGIN CERTIFICATE-----\n", 28);
    char *q = out + 28;
    for (size_t at = 0; at < blen; at += 64) {
        size_t n = blen - at < 64 ? blen - at : 64;
        memcpy(q, b + at, n);
        q += n;
        *q++ = '\n';
    }
    memcpy(q, "-----END CERTIFICATE-----\n", 26);
    PyMem_Free(b);
    return s;
}

/* CERTIFICATE */

static PyObject *new_cert(const unsigned char *der, size_t len) {
    CertObject *c = PyObject_New(CertObject, &CertType);
    if (c == NULL) {
        return NULL;
    }
    mbedtls_x509_crt_init(&c->crt);
    int ret = mbedtls_x509_crt_parse_der(&c->crt, der, len);
    if (ret != 0) {
        Py_DECREF(c);
        return raise_mbed(NULL, ret);
    }
    return (PyObject *)c;
}

static void cert_dealloc(CertObject *c) {
    mbedtls_x509_crt_free(&c->crt);
    PyObject_Free(c);
}

static PyObject *cert_public_bytes(CertObject *c, PyObject *args, PyObject *kw) {
    static char *kwlist[] = {"format", NULL};
    int format = ENC_PEM;
    if (!PyArg_ParseTupleAndKeywords(args, kw, "|i:public_bytes", kwlist, &format)) {
        return NULL;
    }
    if (format == ENC_DER) {
        return PyBytes_FromStringAndSize((const char *)c->crt.raw.p, (Py_ssize_t)c->crt.raw.len);
    }
    if (format == ENC_PEM) {
        return cert_pem(c->crt.raw.p, c->crt.raw.len);
    }
    PyErr_SetString(PyExc_ValueError, "Unsupported format");
    return NULL;
}

static PyObject *cert_get_info(CertObject *c, PyObject *unused) {
    return cert_dict(&c->crt);
}

static PyObject *cert_repr(CertObject *c) {
    char buf[512];
    if (mbedtls_x509_dn_gets(buf, sizeof(buf), &c->crt.subject) < 0) {
        buf[0] = '\0';
    }
    return PyUnicode_FromFormat("<%s '%s'>", Py_TYPE(c)->tp_name, buf);
}

static Py_hash_t cert_hash(CertObject *c) {
    PyObject *b = PyBytes_FromStringAndSize((const char *)c->crt.raw.p, (Py_ssize_t)c->crt.raw.len);
    if (b == NULL) {
        return -1;
    }
    Py_hash_t h = PyObject_Hash(b);
    Py_DECREF(b);
    return h;
}

static PyObject *cert_richcompare(PyObject *a, PyObject *b, int op) {
    if ((op != Py_EQ && op != Py_NE) || !PyObject_TypeCheck(b, &CertType)) {
        Py_RETURN_NOTIMPLEMENTED;
    }
    const mbedtls_x509_buf *x = &((CertObject *)a)->crt.raw, *y = &((CertObject *)b)->crt.raw;
    int eq = x->len == y->len && memcmp(x->p, y->p, x->len) == 0;
    return PyBool_FromLong(op == Py_EQ ? eq : !eq);
}

static PyMethodDef cert_methods[] = {
    {"public_bytes", (PyCFunction)(void (*)(void))cert_public_bytes, METH_VARARGS | METH_KEYWORDS, NULL},
    {"get_info", (PyCFunction)cert_get_info, METH_NOARGS, NULL},
    {NULL, NULL, 0, NULL},
};

static PyTypeObject CertType = {
    PyVarObject_HEAD_INIT(NULL, 0)
    .tp_name = "_ssl.Certificate",
    .tp_basicsize = sizeof(CertObject),
    .tp_dealloc = (destructor)cert_dealloc,
    .tp_repr = (reprfunc)cert_repr,
    .tp_hash = (hashfunc)cert_hash,
    .tp_flags = Py_TPFLAGS_DEFAULT,
    .tp_richcompare = cert_richcompare,
    .tp_methods = cert_methods,
};

/* MEMORY BIO */

static PyObject *bio_new(PyTypeObject *type, PyObject *args, PyObject *kw) {
    if (!no_keywords("MemoryBIO", kw) || !PyArg_ParseTuple(args, ":MemoryBIO")) {
        return NULL;
    }
    BioObject *b = (BioObject *)type->tp_alloc(type, 0);
    return (PyObject *)b;
}

static void bio_dealloc(BioObject *b) {
    PyMem_Free(b->buf);
    Py_TYPE(b)->tp_free((PyObject *)b);
}

static int bio_append(BioObject *b, const unsigned char *p, size_t n) {
    if (b->start > 0 && b->start + b->len + n > b->cap) {
        memmove(b->buf, b->buf + b->start, b->len);
        b->start = 0;
    }
    if (b->len + n > b->cap) {
        size_t cap = b->cap ? b->cap : 16384;
        while (cap < b->len + n) {
            cap *= 2;
        }
        unsigned char *nb = PyMem_Realloc(b->buf, cap);
        if (nb == NULL) {
            return -1;
        }
        b->buf = nb;
        b->cap = cap;
    }
    memcpy(b->buf + b->start + b->len, p, n);
    b->len += n;
    return 0;
}

static size_t bio_take(BioObject *b, unsigned char *p, size_t n) {
    if (n > b->len) {
        n = b->len;
    }
    memcpy(p, b->buf + b->start, n);
    b->start += n;
    b->len -= n;
    if (b->len == 0) {
        b->start = 0;
    }
    return n;
}

static PyObject *bio_read(BioObject *b, PyObject *args) {
    Py_ssize_t size = -1;
    if (!PyArg_ParseTuple(args, "|n:read", &size)) {
        return NULL;
    }
    size_t n = size < 0 || (size_t)size > b->len ? b->len : (size_t)size;
    PyObject *r = PyBytes_FromStringAndSize(NULL, (Py_ssize_t)n);
    if (r != NULL) {
        bio_take(b, (unsigned char *)PyBytes_AS_STRING(r), n);
    }
    return r;
}

static PyObject *bio_write(BioObject *b, PyObject *args) {
    Py_buffer v;
    if (!PyArg_ParseTuple(args, "y*:write", &v)) {
        return NULL;
    }
    if (v.len > INT_MAX) {
        PyBuffer_Release(&v);
        return PyErr_Format(PyExc_OverflowError, "string longer than %d bytes", INT_MAX);
    }
    if (b->eof) {
        PyBuffer_Release(&v);
        return raise_error(SSLError, E_SSL, NULL, NULL, "cannot write() after write_eof()");
    }
    if (bio_append(b, v.buf, (size_t)v.len) < 0) {
        PyBuffer_Release(&v);
        return PyErr_NoMemory();
    }
    Py_ssize_t n = v.len;
    PyBuffer_Release(&v);
    return PyLong_FromSsize_t(n);
}

static PyObject *bio_write_eof(BioObject *b, PyObject *unused) {
    b->eof = 1;
    Py_RETURN_NONE;
}

static PyObject *bio_get_pending(BioObject *b, void *c) {
    return PyLong_FromSize_t(b->len);
}

static PyObject *bio_get_eof(BioObject *b, void *c) {
    return PyBool_FromLong(b->eof && b->len == 0);
}

static PyMethodDef bio_methods[] = {
    {"read", (PyCFunction)bio_read, METH_VARARGS, NULL},
    {"write", (PyCFunction)bio_write, METH_VARARGS, NULL},
    {"write_eof", (PyCFunction)bio_write_eof, METH_NOARGS, NULL},
    {NULL, NULL, 0, NULL},
};

static PyGetSetDef bio_getset[] = {
    {"pending", (getter)bio_get_pending, NULL, NULL, NULL},
    {"eof", (getter)bio_get_eof, NULL, NULL, NULL},
    {NULL, NULL, NULL, NULL, NULL},
};

static PyTypeObject BioType = {
    PyVarObject_HEAD_INIT(NULL, 0)
    .tp_name = "_ssl.MemoryBIO",
    .tp_basicsize = sizeof(BioObject),
    .tp_dealloc = (destructor)bio_dealloc,
    .tp_flags = Py_TPFLAGS_DEFAULT,
    .tp_methods = bio_methods,
    .tp_getset = bio_getset,
    .tp_new = bio_new,
};

/* SESSION */

static void sess_dealloc(SessObject *s) {
    mbedtls_ssl_session_free(&s->s);
    Py_XDECREF(s->ctx);
    PyObject_Free(s);
}

static PyObject *sess_get_id(SessObject *s, void *c) {
    return PyBytes_FromStringAndSize((const char *)s->s.id, (Py_ssize_t)s->s.id_len);
}

static PyObject *sess_get_time(SessObject *s, void *c) {
    return PyLong_FromLongLong((long long)s->s.start);
}

static PyObject *sess_get_timeout(SessObject *s, void *c) {
    return PyLong_FromUnsignedLong(s->s.ticket_lifetime ? s->s.ticket_lifetime : 7200);
}

static PyObject *sess_get_hint(SessObject *s, void *c) {
    return PyLong_FromUnsignedLong(s->s.ticket_lifetime);
}

static PyObject *sess_get_has_ticket(SessObject *s, void *c) {
    return PyBool_FromLong(s->s.ticket_len > 0);
}

static PyObject *sess_richcompare(PyObject *a, PyObject *b, int op) {
    if ((op != Py_EQ && op != Py_NE) || !PyObject_TypeCheck(b, &SessType)) {
        Py_RETURN_NOTIMPLEMENTED;
    }
    const mbedtls_ssl_session *x = &((SessObject *)a)->s, *y = &((SessObject *)b)->s;
    int eq = a == b || (x->id_len == y->id_len && memcmp(x->id, y->id, x->id_len) == 0 &&
                        x->ticket_len == y->ticket_len &&
                        (x->ticket_len == 0 || memcmp(x->ticket, y->ticket, x->ticket_len) == 0));
    return PyBool_FromLong(op == Py_EQ ? eq : !eq);
}

static PyGetSetDef sess_getset[] = {
    {"id", (getter)sess_get_id, NULL, NULL, NULL},
    {"time", (getter)sess_get_time, NULL, NULL, NULL},
    {"timeout", (getter)sess_get_timeout, NULL, NULL, NULL},
    {"ticket_lifetime_hint", (getter)sess_get_hint, NULL, NULL, NULL},
    {"has_ticket", (getter)sess_get_has_ticket, NULL, NULL, NULL},
    {NULL, NULL, NULL, NULL, NULL},
};

static PyTypeObject SessType = {
    PyVarObject_HEAD_INIT(NULL, 0)
    .tp_name = "_ssl.SSLSession",
    .tp_basicsize = sizeof(SessObject),
    .tp_dealloc = (destructor)sess_dealloc,
    .tp_hash = PyObject_HashNotImplemented,
    .tp_flags = Py_TPFLAGS_DEFAULT,
    .tp_richcompare = sess_richcompare,
    .tp_getset = sess_getset,
};

/* CIPHER SUITES */

static void replace(char *s, const char *from, const char *to) {
    size_t fl = strlen(from), tl = strlen(to);
    char *p = s;
    while ((p = strstr(p, from)) != NULL) {
        memmove(p + tl, p + fl, strlen(p + fl) + 1);
        memcpy(p, to, tl);
        p += tl;
    }
}

/* OpenSSL's names: TLS_AES_128_GCM_SHA256, ECDHE-RSA-AES128-GCM-SHA256: */
static void suite_name(const char *m, char *out, size_t n) {
    if (strncmp(m, "TLS1-3-", 7) == 0) {
        snprintf(out, n, "TLS_%s", m + 7);
        for (char *p = out; *p; p++) {
            if (*p == '-') {
                *p = '_';
            }
        }
        return;
    }
    snprintf(out, n, "%s", strncmp(m, "TLS-", 4) == 0 ? m + 4 : m);
    char *w = strstr(out, "-WITH-");
    if (w != NULL) {
        memmove(w + 1, w + 6, strlen(w + 6) + 1);
    }
    replace(out, "CHACHA20-POLY1305-SHA256", "CHACHA20-POLY1305");
    replace(out, "AES-", "AES");
    replace(out, "CAMELLIA-", "CAMELLIA");
    replace(out, "ARIA-", "ARIA");
    replace(out, "-CBC", "");
    replace(out, "CCM-8", "CCM8");
}

static int is_tls13(const mbedtls_ssl_ciphersuite_t *cs) {
    return cs->min_tls_version == MBEDTLS_SSL_VERSION_TLS1_3;
}

static int ends_with(const char *s, const char *t) {
    size_t a = strlen(s), b = strlen(t);
    return a >= b && strcmp(s + a - b, t) == 0;
}

/* One word of OpenSSL's cipher strings ("AESGCM", "aRSA"): */
static int word_match(const mbedtls_ssl_ciphersuite_t *cs, const char *w) {
    const char *nm = cs->name;
    int kx = cs->key_exchange;
    int aes = strstr(nm, "-AES-") != NULL;
#define IS(x) (strcmp(w, x) == 0)
    if (IS("ALL") || IS("DEFAULT") || IS("HIGH") || IS("TLSv1.2")) {
        return 1;
    }
    if (IS("ECDH") || IS("ECDHE") || IS("EECDH") || IS("kEECDH") || IS("kECDHE") || IS("kECDH")) {
        return kx == MBEDTLS_KEY_EXCHANGE_ECDHE_RSA || kx == MBEDTLS_KEY_EXCHANGE_ECDHE_ECDSA;
    }
    if (IS("RSA") || IS("aRSA")) {
        return kx == MBEDTLS_KEY_EXCHANGE_ECDHE_RSA;
    }
    if (IS("ECDSA") || IS("aECDSA")) {
        return kx == MBEDTLS_KEY_EXCHANGE_ECDHE_ECDSA;
    }
    if (IS("PSK") || IS("aPSK")) {
        return kx == MBEDTLS_KEY_EXCHANGE_PSK || kx == MBEDTLS_KEY_EXCHANGE_ECDHE_PSK;
    }
    if (IS("kPSK")) {
        return kx == MBEDTLS_KEY_EXCHANGE_PSK;
    }
    if (IS("ECDHEPSK") || IS("kECDHEPSK")) {
        return kx == MBEDTLS_KEY_EXCHANGE_ECDHE_PSK;
    }
    if (IS("AES")) {
        return aes;
    }
    if (IS("AES128")) {
        return strstr(nm, "-AES-128-") != NULL;
    }
    if (IS("AES256")) {
        return strstr(nm, "-AES-256-") != NULL;
    }
    if (IS("AESGCM")) {
        return aes && strstr(nm, "-GCM") != NULL;
    }
    if (IS("AESCCM")) {
        return aes && strstr(nm, "-CCM") != NULL;
    }
    if (IS("AESCCM8")) {
        return aes && strstr(nm, "-CCM-8") != NULL;
    }
    if (IS("CHACHA20")) {
        return strstr(nm, "CHACHA20") != NULL;
    }
    if (IS("CAMELLIA") || IS("CAMELLIA128") || IS("CAMELLIA256")) {
        return strstr(nm, w[8] ? (w[8] == '1' ? "CAMELLIA-128" : "CAMELLIA-256") : "CAMELLIA") != NULL;
    }
    if (IS("ARIA") || IS("ARIA128") || IS("ARIA256")) {
        return strstr(nm, w[4] ? (w[4] == '1' ? "ARIA-128" : "ARIA-256") : "ARIA") != NULL;
    }
    if (IS("ARIAGCM")) {
        return strstr(nm, "ARIA") != NULL && strstr(nm, "-GCM") != NULL;
    }
    if (IS("AEAD")) {
        return strstr(nm, "-GCM") || strstr(nm, "-CCM") || strstr(nm, "CHACHA20");
    }
    if (IS("SHA1") || IS("SHA")) {
        return ends_with(nm, "-SHA");
    }
    if (IS("SHA256")) {
        return ends_with(nm, "-SHA256");
    }
    if (IS("SHA384")) {
        return ends_with(nm, "-SHA384");
    }
#undef IS
    return 0;
}

/* A cipher string's element: a suite's name or words joined by +: */
static int token_match(const mbedtls_ssl_ciphersuite_t *cs, const char *t) {
    char name[64];
    suite_name(cs->name, name, sizeof(name));
    if (strcmp(t, name) == 0 || strcmp(t, cs->name) == 0) {
        return 1;
    }
    char w[64];
    const char *p = t;
    while (*p) {
        size_t n = strcspn(p, "+");
        if (n == 0 || n >= sizeof(w)) {
            return 0;
        }
        memcpy(w, p, n);
        w[n] = '\0';
        if (!word_match(cs, w)) {
            return 0;
        }
        p += n;
        if (*p == '+') {
            p++;
        }
    }
    return 1;
}

/* TLS 1.3's suites and spec's for TLS 1.2 in Mbed TLS's order,
   0-terminated; NULL with *fail 0 (no TLS 1.2 suite) or -1 (memory): */
static int *select_suites(const char *spec, int *fail) {
    const int *all = mbedtls_ssl_list_ciphersuites();
    size_t n = 0;
    while (all[n]) {
        n++;
    }
    int *out = PyMem_Calloc(n + 1, sizeof(int));
    if (out == NULL) {
        *fail = -1;
        return NULL;
    }
    size_t o = 0;
    int tls12 = 0;
    for (size_t i = 0; i < n; i++) {
        const mbedtls_ssl_ciphersuite_t *cs = mbedtls_ssl_ciphersuite_from_id(all[i]);
        if (cs == NULL) {
            continue;
        }
        if (is_tls13(cs)) {
            out[o++] = all[i];
            continue;
        }
        int in = 0, out_ = 0;
        const char *p = spec;
        while (*p) {
            size_t len = strcspn(p, ":, ;");
            if (len > 0 && len < 128) {
                char t[128];
                memcpy(t, p, len);
                t[len] = '\0';
                char *q = t;
                int neg = 0;
                if (*q == '!' || *q == '-') {
                    neg = 1;
                    q++;
                } else if (*q == '+') {
                    q++;
                }
                if (*q != '@' && *q != '\0' && token_match(cs, q)) {
                    if (neg) {
                        out_ = 1;
                    } else {
                        in = 1;
                    }
                }
            }
            p += len;
            if (*p) {
                p++;
            }
        }
        if (in && !out_) {
            out[o++] = all[i];
            tls12++;
        }
    }
    if (tls12 == 0) {
        PyMem_Free(out);
        *fail = 0;
        return NULL;
    }
    return out;
}

static PyObject *suite_tuple(int id) {
    const mbedtls_ssl_ciphersuite_t *cs = mbedtls_ssl_ciphersuite_from_id(id);
    if (cs == NULL) {
        Py_RETURN_NONE;
    }
    char name[64];
    suite_name(cs->name, name, sizeof(name));
    return Py_BuildValue("(ssi)", name, is_tls13(cs) ? "TLSv1.3" : "TLSv1.2",
                         (int)mbedtls_ssl_ciphersuite_get_cipher_key_bitlen(cs));
}

/* get_ciphers()'s dictionary: */
static PyObject *suite_dict(int id) {
    const mbedtls_ssl_ciphersuite_t *cs = mbedtls_ssl_ciphersuite_from_id(id);
    if (cs == NULL) {
        Py_RETURN_NONE;
    }
    char name[64], sym[40], desc[200];
    const char *nm = cs->name;
    int bits = (int)mbedtls_ssl_ciphersuite_get_cipher_key_bitlen(cs);
    int tls13 = is_tls13(cs);
    int chacha = strstr(nm, "CHACHA20") != NULL;
    int gcm = strstr(nm, "-GCM") != NULL, ccm = strstr(nm, "-CCM") != NULL;
    const char *alg = chacha ? "chacha20" : strstr(nm, "CAMELLIA") ? "camellia"
                      : strstr(nm, "ARIA") ? "aria" : "aes";
    if (chacha) {
        snprintf(sym, sizeof(sym), "chacha20-poly1305");
    } else {
        snprintf(sym, sizeof(sym), "%s-%d-%s", alg, bits, gcm ? "gcm" : ccm ? "ccm" : "cbc");
    }
    const char *digest = (gcm || ccm || chacha) ? NULL
                         : ends_with(nm, "-SHA384") ? "sha384"
                         : ends_with(nm, "-SHA256") ? "sha256" : "sha1";
    const char *kea = "kx-any", *auth = "auth-any";
    switch (cs->key_exchange) {
    case MBEDTLS_KEY_EXCHANGE_ECDHE_RSA:
        kea = "kx-ecdhe";
        auth = "auth-rsa";
        break;
    case MBEDTLS_KEY_EXCHANGE_ECDHE_ECDSA:
        kea = "kx-ecdhe";
        auth = "auth-ecdsa";
        break;
    case MBEDTLS_KEY_EXCHANGE_PSK:
        kea = "kx-psk";
        auth = "auth-psk";
        break;
    case MBEDTLS_KEY_EXCHANGE_ECDHE_PSK:
        kea = "kx-ecdhe-psk";
        auth = "auth-psk";
        break;
    }
    if (tls13) {
        kea = "kx-any";
        auth = "auth-any";
    }
    suite_name(nm, name, sizeof(name));
    snprintf(desc, sizeof(desc), "%-30s %s Kx=%s Au=%s Enc=%s Mac=%s", name,
             tls13 ? "TLSv1.3" : "TLSv1.2", kea + 3, auth + 5, sym, digest ? digest : "AEAD");
    return Py_BuildValue("{sisssssssOsisisssssssz}", "id", 0x03000000 | id, "name", name,
                         "protocol", tls13 ? "TLSv1.3" : "TLSv1.2", "description", desc,
                         "aead", (gcm || ccm || chacha) ? Py_True : Py_False,
                         "alg_bits", bits, "strength_bits", bits, "symmetric", sym,
                         "kea", kea, "auth", auth, "digest", digest);
}

/* CONTEXT */

static void ctx_free_own(CtxObject *c) {
    while (c->own != NULL) {
        keypair *k = c->own;
        c->own = k->next;
        mbedtls_x509_crt_free(&k->crt);
        mbedtls_pk_free(&k->pk);
        PyMem_Free(k);
    }
}

static PyObject *ctx_new(PyTypeObject *type, PyObject *args, PyObject *kw) {
    int proto;
    if (!no_keywords("_SSLContext", kw) || !PyArg_ParseTuple(args, "i:_SSLContext", &proto)) {
        return NULL;
    }
    switch (proto) {
    case P_TLS:
        if (PyErr_WarnEx(PyExc_DeprecationWarning, "ssl.PROTOCOL_TLS is deprecated", 2) < 0) {
            return NULL;
        }
        break;
    case P_TLS1_2:
        if (PyErr_WarnEx(PyExc_DeprecationWarning, "ssl.PROTOCOL_TLSv1_2 is deprecated", 2) < 0) {
            return NULL;
        }
        break;
    case P_TLS1:
    case P_TLS1_1:
        if (PyErr_WarnEx(PyExc_DeprecationWarning, proto == P_TLS1 ? "ssl.PROTOCOL_TLSv1 is deprecated"
                         : "ssl.PROTOCOL_TLSv1_1 is deprecated", 2) < 0) {
            return NULL;
        }
        return PyErr_Format(PyExc_ValueError, "invalid or unsupported protocol version %i", proto);
    case P_TLS_CLIENT:
    case P_TLS_SERVER:
        break;
    default:
        return PyErr_Format(PyExc_ValueError, "invalid or unsupported protocol version %i", proto);
    }
    CtxObject *c = (CtxObject *)type->tp_alloc(type, 0);
    if (c == NULL) {
        return NULL;
    }
    c->protocol = proto;
    mbedtls_x509_crt_init(&c->ca);
    if (proto == P_TLS_CLIENT) {
        c->verify_mode = CERT_REQUIRED;
        c->check_hostname = 1;
    }
    c->verify_flags = VF_TRUSTED_FIRST;
    c->host_flags = HF_NO_PARTIAL_WILDCARDS;
    c->options = OP_ALL | OP_NO_SSLv3 | OP_NO_COMPRESSION | OP_CIPHER_SERVER_PREFERENCE |
                 OP_ENABLE_MIDDLEBOX_COMPAT;
    c->min_version = proto == P_TLS1_2 ? V_TLS1_2 : V_TLS1_2;
    c->max_version = proto == P_TLS1_2 ? V_TLS1_2 : 0;
    c->num_tickets = 2;
    int fail = 0;
    c->suites = select_suites(DEFAULT_CIPHERS, &fail);
    if (c->suites == NULL) {
        Py_DECREF(c);
        return fail ? PyErr_NoMemory() : raise_error(SSLError, E_SSL, NULL, NULL, "No cipher can be selected.");
    }
    return (PyObject *)c;
}

static int ctx_traverse(CtxObject *c, visitproc visit, void *arg) {
    Py_VISIT(c->sni_cb);
    Py_VISIT(c->msg_cb);
    Py_VISIT(c->keylog);
    return 0;
}

static int ctx_clear(CtxObject *c) {
    Py_CLEAR(c->sni_cb);
    Py_CLEAR(c->msg_cb);
    Py_CLEAR(c->keylog);
    return 0;
}

static void ctx_dealloc(CtxObject *c) {
    PyTypeObject *tp = Py_TYPE(c);
    PyObject_GC_UnTrack(c);
    ctx_clear(c);
    Py_CLEAR(c->keylog_path);
    Py_CLEAR(c->capaths);
    mbedtls_x509_crt_free(&c->ca);
    ctx_free_own(c);
    PyMem_Free(c->suites);
    PyMem_Free(c->alpn);
    tp->tp_free((PyObject *)c);
}

/* The certificate's public key that of the private one; Mbed TLS's
   check_pair refuses RSA keys pkparse made: */
static int key_matches(const mbedtls_pk_context *pub, const mbedtls_pk_context *prv) {
    unsigned char a[2600], b[2600];
    int la = mbedtls_pk_write_pubkey_der(pub, a, sizeof(a));
    int lb = mbedtls_pk_write_pubkey_der(prv, b, sizeof(b));
    if (la <= 0 || lb <= 0) {
        return mbedtls_pk_check_pair(pub, prv) == 0;
    }
    return la == lb && memcmp(a + sizeof(a) - la, b + sizeof(b) - lb, (size_t)la) == 0;
}

static PyObject *ctx_load_cert_chain(CtxObject *c, PyObject *args, PyObject *kw) {
    static char *kwlist[] = {"certfile", "keyfile", "password", NULL};
    PyObject *certfile, *keyfile = Py_None, *password = Py_None;
    if (!PyArg_ParseTupleAndKeywords(args, kw, "O|OO:load_cert_chain", kwlist, &certfile,
                                     &keyfile, &password)) {
        return NULL;
    }
    if (password != Py_None && !PyCallable_Check(password) && !PyUnicode_Check(password) &&
        !PyBytes_Check(password) && !PyByteArray_Check(password)) {
        PyErr_SetString(PyExc_TypeError, "password should be a string or callable");
        return NULL;
    }
    size_t clen, klen;
    unsigned char *cbuf = read_file(certfile, &clen), *kbuf = NULL;
    if (cbuf == NULL) {
        return NULL;
    }
    if (keyfile != Py_None) {
        kbuf = read_file(keyfile, &klen);
        if (kbuf == NULL) {
            PyMem_Free(cbuf);
            return NULL;
        }
    } else {
        kbuf = cbuf;
        klen = clen;
    }
    PyObject *pw = NULL;
    keypair *k = PyMem_Calloc(1, sizeof(keypair));
    if (k == NULL) {
        PyErr_NoMemory();
        goto fail;
    }
    mbedtls_x509_crt_init(&k->crt);
    mbedtls_pk_init(&k->pk);
    int found = 0, err = 0;
    if (add_pem(&k->crt, cbuf, 0, &found, &err) == 0) {
        raise_error(SSLError, E_SSL, "SSL", NULL, "PEM lib");
        goto fail;
    }
    int ret = mbedtls_pk_parse_key(&k->pk, kbuf, klen + 1, NULL, 0);
    if (ret == MBEDTLS_ERR_PK_PASSWORD_REQUIRED || ret == MBEDTLS_ERR_PEM_PASSWORD_REQUIRED) {
        if (password == Py_None) {
            raise_error(SSLError, E_SSL, "PEM", "BAD_PASSWORD_READ", "bad password read");
            goto fail;
        }
        pw = PyCallable_Check(password) ? PyObject_CallNoArgs(password) : Py_NewRef(password);
        if (pw == NULL) {
            goto fail;
        }
        if (PyUnicode_Check(pw)) {
            Py_SETREF(pw, PyUnicode_AsUTF8String(pw));
            if (pw == NULL) {
                goto fail;
            }
        } else if (PyByteArray_Check(pw)) {
            Py_SETREF(pw, PyBytes_FromObject(pw));
            if (pw == NULL) {
                goto fail;
            }
        } else if (!PyBytes_Check(pw)) {
            PyErr_Format(PyExc_TypeError, "password callback must return a string");
            goto fail;
        }
        if (PyBytes_GET_SIZE(pw) > PASSWORD_MAX) {
            PyErr_Format(PyExc_ValueError, "password cannot be longer than %d bytes", PASSWORD_MAX);
            goto fail;
        }
        ret = mbedtls_pk_parse_key(&k->pk, kbuf, klen + 1, (const unsigned char *)PyBytes_AS_STRING(pw),
                                   (size_t)PyBytes_GET_SIZE(pw));
    }
    if (ret == MBEDTLS_ERR_PK_PASSWORD_MISMATCH || ret == MBEDTLS_ERR_PEM_PASSWORD_MISMATCH) {
        raise_error(SSLError, E_SSL, "EVP", "BAD_DECRYPT", "bad decrypt");
        goto fail;
    }
    if (ret != 0) {
        raise_error(SSLError, E_SSL, "SSL", NULL, "PEM lib");
        goto fail;
    }
    if (!key_matches(&k->crt.pk, &k->pk)) {
        raise_error(SSLError, E_SSL, "X509", "KEY_VALUES_MISMATCH", "key values mismatch");
        goto fail;
    }
    for (keypair *o = c->own; o != NULL; o = o->next) {
        if (mbedtls_pk_get_key_type(&o->pk) == mbedtls_pk_get_key_type(&k->pk)) {
            o->active = 0;
        }
    }
    k->active = 1;
    k->next = c->own;
    c->own = k;
    Py_XDECREF(pw);
    if (kbuf != cbuf) {
        PyMem_Free(kbuf);
    }
    PyMem_Free(cbuf);
    Py_RETURN_NONE;
fail:
    if (k != NULL) {
        mbedtls_x509_crt_free(&k->crt);
        mbedtls_pk_free(&k->pk);
        PyMem_Free(k);
    }
    Py_XDECREF(pw);
    if (kbuf != cbuf) {
        PyMem_Free(kbuf);
    }
    PyMem_Free(cbuf);
    return NULL;
}

/* Every file of a folder; unreadable ones skipped: */
static void load_dir(CtxObject *c, const char *dir) {
    DIR *d = opendir(dir);
    if (d == NULL) {
        return;
    }
    struct dirent *e;
    char path[1024];
    while ((e = readdir(d)) != NULL) {
        if (e->d_name[0] == '.') {
            continue;
        }
        snprintf(path, sizeof(path), "%s/%s", dir, e->d_name);
        PyObject *p = PyUnicode_DecodeFSDefault(path);
        if (p == NULL) {
            PyErr_Clear();
            continue;
        }
        size_t len;
        unsigned char *buf = read_file(p, &len);
        Py_DECREF(p);
        if (buf == NULL) {
            PyErr_Clear();
            continue;
        }
        int found = 0, err = 0;
        add_pem(&c->ca, buf, 1, &found, &err);
        PyMem_Free(buf);
    }
    closedir(d);
}

static int add_capath(CtxObject *c, PyObject *path) {
    PyObject *b = NULL;
    if (!PyUnicode_FSConverter(path, &b)) {
        return -1;
    }
    if (c->capaths == NULL && (c->capaths = PyList_New(0)) == NULL) {
        Py_DECREF(b);
        return -1;
    }
    int r = PyList_Append(c->capaths, b);
    Py_DECREF(b);
    return r;
}

static void load_capaths(CtxObject *c) {
    if (c->capaths == NULL) {
        return;
    }
    for (Py_ssize_t i = 0; i < PyList_GET_SIZE(c->capaths); i++) {
        load_dir(c, PyBytes_AS_STRING(PyList_GET_ITEM(c->capaths, i)));
    }
    Py_CLEAR(c->capaths);
}

static PyObject *ctx_load_verify_locations(CtxObject *c, PyObject *args, PyObject *kw) {
    static char *kwlist[] = {"cafile", "capath", "cadata", NULL};
    PyObject *cafile = Py_None, *capath = Py_None, *cadata = Py_None;
    if (!PyArg_ParseTupleAndKeywords(args, kw, "|OOO:load_verify_locations", kwlist, &cafile,
                                     &capath, &cadata)) {
        return NULL;
    }
    if (cafile == Py_None && capath == Py_None && cadata == Py_None) {
        PyErr_SetString(PyExc_TypeError, "cafile, capath and cadata cannot be all omitted");
        return NULL;
    }
    int err = 0;
    if (cadata != Py_None) {
        if (PyUnicode_Check(cadata)) {
            PyObject *b = PyUnicode_AsASCIIString(cadata);
            if (b == NULL) {
                return NULL;
            }
            int found = 0;
            int n = add_pem(&c->ca, (const unsigned char *)PyBytes_AS_STRING(b), 1, &found, &err);
            Py_DECREF(b);
            if (found == 0) {
                return raise_error(SSLError, E_SSL, "PEM", "NO_START_LINE",
                                   "no start line: cadata does not contain a certificate");
            }
            if (err != 0) {
                return raise_error(SSLError, E_SSL, "X509", NULL, "PEM lib");
            }
            (void)n;
        } else {
            Py_buffer v;
            if (PyObject_GetBuffer(cadata, &v, PyBUF_SIMPLE) < 0) {
                PyErr_Format(PyExc_TypeError,
                             "cadata should be an ASCII string or a bytes-like object");
                return NULL;
            }
            int n = add_der(&c->ca, v.buf, (size_t)v.len, &err);
            PyBuffer_Release(&v);
            if (n < 0) {
                return raise_error(SSLError, E_SSL, "ASN1", "NOT_ENOUGH_DATA",
                                   "not enough data: cadata does not contain a certificate");
            }
            if (n == 0 && err != 0) {
                return raise_mbed(NULL, err);
            }
        }
    }
    if (cafile != Py_None) {
        size_t len;
        unsigned char *buf = read_file(cafile, &len);
        if (buf == NULL) {
            return NULL;
        }
        int found = 0;
        add_pem(&c->ca, buf, 1, &found, &err);
        PyMem_Free(buf);
        if (found == 0) {
            return raise_error(SSLError, E_SSL, "X509", "NO_CERTIFICATE_OR_CRL_FOUND",
                               "no certificate or crl found");
        }
        if (err != 0) {
            return raise_error(SSLError, E_SSL, "X509", NULL, "PEM lib");
        }
    }
    if (capath != Py_None && add_capath(c, capath) < 0) {
        return NULL;
    }
    Py_RETURN_NONE;
}

static PyObject *ctx_load_dh_params(CtxObject *c, PyObject *path) {
    /* Mbed TLS has only RFC 7919's groups; the file is checked only: */
    size_t len;
    unsigned char *buf = read_file(path, &len);
    if (buf == NULL) {
        return NULL;
    }
    int ok = strstr((const char *)buf, "-----BEGIN DH PARAMETERS-----") != NULL;
    PyMem_Free(buf);
    if (!ok) {
        return raise_error(SSLError, E_SSL, "PEM", "NO_START_LINE", "no start line");
    }
    Py_RETURN_NONE;
}

static PyObject *ctx_set_default_verify_paths(CtxObject *c, PyObject *unused) {
    const char *f = getenv("SSL_CERT_FILE"), *d = getenv("SSL_CERT_DIR");
    PyObject *p = PyUnicode_DecodeFSDefault(f && *f ? f : ZDOS_SSL_CAFILE);
    if (p == NULL) {
        return NULL;
    }
    size_t len;
    unsigned char *buf = read_file(p, &len);
    Py_DECREF(p);
    if (buf == NULL) {
        PyErr_Clear();
    } else {
        int found = 0, err = 0;
        add_pem(&c->ca, buf, 1, &found, &err);
        PyMem_Free(buf);
    }
    const char *dir = d && *d ? d : ZDOS_SSL_CAPATH;
    if (dir[0]) {
        PyObject *p = PyUnicode_DecodeFSDefault(dir);
        int r = p ? add_capath(c, p) : -1;
        Py_XDECREF(p);
        if (r < 0) {
            return NULL;
        }
    }
    Py_RETURN_NONE;
}

static PyObject *ctx_get_ca_certs(CtxObject *c, PyObject *args, PyObject *kw) {
    static char *kwlist[] = {"binary_form", NULL};
    int binary = 0;
    if (!PyArg_ParseTupleAndKeywords(args, kw, "|p:get_ca_certs", kwlist, &binary)) {
        return NULL;
    }
    PyObject *list = PyList_New(0);
    if (list == NULL) {
        return NULL;
    }
    for (const mbedtls_x509_crt *crt = &c->ca; crt != NULL && crt->raw.len; crt = crt->next) {
        if (!is_ca(crt)) {
            continue;
        }
        PyObject *v = binary ? PyBytes_FromStringAndSize((const char *)crt->raw.p, (Py_ssize_t)crt->raw.len)
                             : cert_dict(crt);
        if (v == NULL || PyList_Append(list, v) < 0) {
            Py_XDECREF(v);
            Py_DECREF(list);
            return NULL;
        }
        Py_DECREF(v);
    }
    return list;
}

static PyObject *ctx_cert_store_stats(CtxObject *c, PyObject *unused) {
    return Py_BuildValue("{sisisi}", "x509", chain_count(&c->ca, 0), "crl", 0, "x509_ca",
                         chain_count(&c->ca, 1));
}

static PyObject *ctx_session_stats(CtxObject *c, PyObject *unused) {
    return Py_BuildValue("{slslslslslslslslslslsl}", "number", 0L, "connect", c->connects,
                         "connect_good", c->connects_good, "connect_renegotiate", 0L,
                         "accept", c->accepts, "accept_good", c->accepts_good,
                         "accept_renegotiate", 0L, "hits", 0L, "misses", 0L, "timeouts", 0L,
                         "cache_full", 0L);
}

static PyObject *ctx_set_ciphers(CtxObject *c, PyObject *args) {
    const char *spec;
    if (!PyArg_ParseTuple(args, "s:set_ciphers", &spec)) {
        return NULL;
    }
    int fail = 0;
    int *s = select_suites(spec, &fail);
    if (s == NULL) {
        return fail ? PyErr_NoMemory() : raise_error(SSLError, E_SSL, NULL, NULL, "No cipher can be selected.");
    }
    PyMem_Free(c->suites);
    c->suites = s;
    Py_RETURN_NONE;
}

static PyObject *ctx_get_ciphers(CtxObject *c, PyObject *unused) {
    PyObject *list = PyList_New(0);
    if (list == NULL) {
        return NULL;
    }
    for (int *s = c->suites; *s; s++) {
        PyObject *d = suite_dict(*s);
        if (d == NULL || PyList_Append(list, d) < 0) {
            Py_XDECREF(d);
            Py_DECREF(list);
            return NULL;
        }
        Py_DECREF(d);
    }
    return list;
}

static PyObject *ctx_set_alpn(CtxObject *c, PyObject *args) {
    Py_buffer v;
    if (!PyArg_ParseTuple(args, "y*:_set_alpn_protocols", &v)) {
        return NULL;
    }
    unsigned char *a = PyMem_Malloc(v.len ? (size_t)v.len : 1);
    if (a == NULL) {
        PyBuffer_Release(&v);
        return PyErr_NoMemory();
    }
    memcpy(a, v.buf, (size_t)v.len);
    PyMem_Free(c->alpn);
    c->alpn = a;
    c->alpn_len = v.len;
    PyBuffer_Release(&v);
    Py_RETURN_NONE;
}

static const struct {
    const char *name;
    uint16_t id;
} groups[] = {
    {"prime256v1", MBEDTLS_SSL_IANA_TLS_GROUP_SECP256R1},
    {"secp256r1", MBEDTLS_SSL_IANA_TLS_GROUP_SECP256R1},
    {"P-256", MBEDTLS_SSL_IANA_TLS_GROUP_SECP256R1},
    {"secp384r1", MBEDTLS_SSL_IANA_TLS_GROUP_SECP384R1},
    {"P-384", MBEDTLS_SSL_IANA_TLS_GROUP_SECP384R1},
    {"secp521r1", MBEDTLS_SSL_IANA_TLS_GROUP_SECP521R1},
    {"P-521", MBEDTLS_SSL_IANA_TLS_GROUP_SECP521R1},
    {"secp256k1", MBEDTLS_SSL_IANA_TLS_GROUP_SECP256K1},
    {"brainpoolP256r1", MBEDTLS_SSL_IANA_TLS_GROUP_BP256R1},
    {"brainpoolP384r1", MBEDTLS_SSL_IANA_TLS_GROUP_BP384R1},
    {"brainpoolP512r1", MBEDTLS_SSL_IANA_TLS_GROUP_BP512R1},
    {"X25519", MBEDTLS_SSL_IANA_TLS_GROUP_X25519},
    {"X448", MBEDTLS_SSL_IANA_TLS_GROUP_X448},
};

static PyObject *ctx_set_ecdh_curve(CtxObject *c, PyObject *name) {
    PyObject *b;
    if (PyUnicode_Check(name)) {
        b = PyUnicode_AsUTF8String(name);
    } else if (PyBytes_Check(name)) {
        b = Py_NewRef(name);
    } else {
        PyErr_SetString(PyExc_TypeError, "the curve name must be a str or bytes");
        return NULL;
    }
    if (b == NULL) {
        return NULL;
    }
    for (size_t i = 0; i < sizeof(groups) / sizeof(groups[0]); i++) {
        if (strcmp(groups[i].name, PyBytes_AS_STRING(b)) == 0) {
            c->group = groups[i].id;
            Py_DECREF(b);
            Py_RETURN_NONE;
        }
    }
    Py_DECREF(b);
    return PyErr_Format(PyExc_ValueError, "unknown elliptic curve name %R", name);
}

static PyObject *new_conn(CtxObject *ctx, int server_side, PyObject *hostname,
                          PyObject *owner, PyObject *session, PyObject *sock,
                          BioObject *in, BioObject *out);

static PyObject *ctx_wrap_socket(CtxObject *c, PyObject *args, PyObject *kw) {
    static char *kwlist[] = {"sock", "server_side", "server_hostname", "owner", "session", NULL};
    PyObject *sock, *hostname = Py_None, *owner = Py_None, *session = Py_None;
    int server_side;
    if (!PyArg_ParseTupleAndKeywords(args, kw, "Op|O$OO:_wrap_socket", kwlist, &sock,
                                     &server_side, &hostname, &owner, &session)) {
        return NULL;
    }
    return new_conn(c, server_side, hostname, owner, session, sock, NULL, NULL);
}

static PyObject *ctx_wrap_bio(CtxObject *c, PyObject *args, PyObject *kw) {
    static char *kwlist[] = {"incoming", "outgoing", "server_side", "server_hostname",
                             "owner", "session", NULL};
    PyObject *in, *out, *hostname = Py_None, *owner = Py_None, *session = Py_None;
    int server_side;
    if (!PyArg_ParseTupleAndKeywords(args, kw, "O!O!p|O$OO:_wrap_bio", kwlist, &BioType, &in,
                                     &BioType, &out, &server_side, &hostname, &owner, &session)) {
        return NULL;
    }
    return new_conn(c, server_side, hostname, owner, session, NULL, (BioObject *)in,
                    (BioObject *)out);
}

static PyObject *ctx_get_check_hostname(CtxObject *c, void *x) {
    return PyBool_FromLong(c->check_hostname);
}

static int ctx_set_check_hostname(CtxObject *c, PyObject *v, void *x) {
    int on;
    if (no_delete(v) || (on = PyObject_IsTrue(v)) < 0) {
        return -1;
    }
    if (on && c->verify_mode == CERT_NONE) {
        c->verify_mode = CERT_REQUIRED;
    }
    c->check_hostname = on;
    return 0;
}

static PyObject *ctx_get_verify_mode(CtxObject *c, void *x) {
    return PyLong_FromLong(c->verify_mode);
}

static int ctx_set_verify_mode(CtxObject *c, PyObject *v, void *x) {
    int m;
    if (no_delete(v) || !PyArg_Parse(v, "i", &m)) {
        return -1;
    }
    if (m < CERT_NONE || m > CERT_REQUIRED) {
        PyErr_SetString(PyExc_ValueError, "invalid value for verify_mode");
        return -1;
    }
    if (m == CERT_NONE && c->check_hostname) {
        PyErr_SetString(PyExc_ValueError,
                        "Cannot set verify_mode to CERT_NONE when check_hostname is enabled.");
        return -1;
    }
    c->verify_mode = m;
    return 0;
}

static PyObject *ctx_get_verify_flags(CtxObject *c, void *x) {
    return PyLong_FromUnsignedLong(c->verify_flags);
}

static int ctx_set_verify_flags(CtxObject *c, PyObject *v, void *x) {
    unsigned long f;
    if (no_delete(v) || !PyArg_Parse(v, "k", &f)) {
        return -1;
    }
    c->verify_flags = f;
    return 0;
}

static PyObject *ctx_get_host_flags(CtxObject *c, void *x) {
    return PyLong_FromLong(c->host_flags);
}

static int ctx_set_host_flags(CtxObject *c, PyObject *v, void *x) {
    int f;
    if (no_delete(v) || !PyArg_Parse(v, "i", &f)) {
        return -1;
    }
    c->host_flags = f;
    return 0;
}

static PyObject *ctx_get_options(CtxObject *c, void *x) {
    return PyLong_FromUnsignedLongLong(c->options);
}

static int ctx_set_options(CtxObject *c, PyObject *v, void *x) {
    if (no_delete(v)) {
        return -1;
    }
    int sign = 0;
    if (PyLong_Check(v) && PyLong_GetSign(v, &sign) == 0 && sign < 0) {
        PyErr_SetString(PyExc_ValueError, "options must be non-negative");
        return -1;
    }
    unsigned long long o = PyLong_AsUnsignedLongLong(v);
    if (o == (unsigned long long)-1 && PyErr_Occurred()) {
        return -1;
    }
    if ((o & ~c->options & OP_NO_VERSIONS) &&
        PyErr_WarnEx(PyExc_DeprecationWarning,
                     "ssl.OP_NO_SSL*/ssl.OP_NO_TLS* options are deprecated", 2) < 0) {
        return -1;
    }
    c->options = o;
    return 0;
}

static int version_ok(int v) {
    return v == V_MIN || v == V_MAX || v == V_SSL3 || v == V_TLS1 || v == V_TLS1_1 ||
           v == V_TLS1_2 || v == V_TLS1_3;
}

static int set_version(CtxObject *c, PyObject *v, int max) {
    int n;
    if (no_delete(v) || !PyArg_Parse(v, "i", &n)) {
        return -1;
    }
    if (c->protocol != P_TLS && c->protocol != P_TLS_CLIENT && c->protocol != P_TLS_SERVER) {
        PyErr_SetString(PyExc_ValueError,
                        "The context's protocol doesn't support modification of highest and lowest version.");
        return -1;
    }
    if (!version_ok(n)) {
        PyErr_Format(PyExc_ValueError, "Unsupported TLS/SSL version 0x%x", n);
        return -1;
    }
    /* The ends: 0, as OpenSSL keeps them: */
    if (max) {
        c->max_version = n == V_MAX ? 0 : n == V_MIN ? V_TLS1_2 : n;
    } else {
        c->min_version = n == V_MIN ? 0 : n == V_MAX ? V_TLS1_3 : n;
    }
    return 0;
}

static PyObject *ctx_get_min_version(CtxObject *c, void *x) {
    return PyLong_FromLong(c->min_version ? c->min_version : V_MIN);
}

static int ctx_set_min_version(CtxObject *c, PyObject *v, void *x) {
    return set_version(c, v, 0);
}

static PyObject *ctx_get_max_version(CtxObject *c, void *x) {
    return PyLong_FromLong(c->max_version ? c->max_version : V_MAX);
}

static int ctx_set_max_version(CtxObject *c, PyObject *v, void *x) {
    return set_version(c, v, 1);
}

static PyObject *ctx_get_protocol(CtxObject *c, void *x) {
    return PyLong_FromLong(c->protocol);
}

static PyObject *ctx_get_pha(CtxObject *c, void *x) {
    return PyBool_FromLong(c->post_handshake_auth);
}

static int ctx_set_pha(CtxObject *c, PyObject *v, void *x) {
    int on;
    if (no_delete(v) || (on = PyObject_IsTrue(v)) < 0) {
        return -1;
    }
    c->post_handshake_auth = on;
    return 0;
}

static PyObject *ctx_get_num_tickets(CtxObject *c, void *x) {
    return PyLong_FromLong(c->num_tickets);
}

static int ctx_set_num_tickets(CtxObject *c, PyObject *v, void *x) {
    int n;
    if (no_delete(v) || !PyArg_Parse(v, "i", &n)) {
        return -1;
    }
    if (n < 0) {
        PyErr_SetString(PyExc_ValueError, "value must be non-negative");
        return -1;
    }
    if (c->protocol != P_TLS_SERVER) {
        PyErr_SetString(PyExc_ValueError, "SSLContext is not a server context.");
        return -1;
    }
    c->num_tickets = n;
    return 0;
}

static PyObject *ctx_get_security_level(CtxObject *c, void *x) {
    return PyLong_FromLong(2);
}

static PyObject *ctx_get_sni(CtxObject *c, void *x) {
    return Py_NewRef(c->sni_cb ? c->sni_cb : Py_None);
}

static int ctx_set_sni(CtxObject *c, PyObject *v, void *x) {
    if (no_delete(v)) {
        return -1;
    }
    if (c->protocol == P_TLS_CLIENT) {
        PyErr_SetString(PyExc_ValueError, "sni_callback cannot be set on TLS_CLIENT context");
        return -1;
    }
    if (v == Py_None) {
        Py_CLEAR(c->sni_cb);
        return 0;
    }
    if (!PyCallable_Check(v)) {
        PyErr_SetString(PyExc_TypeError, "not a callable object");
        return -1;
    }
    Py_XSETREF(c->sni_cb, Py_NewRef(v));
    return 0;
}

static PyObject *ctx_get_msg_cb(CtxObject *c, void *x) {
    return Py_NewRef(c->msg_cb ? c->msg_cb : Py_None);
}

static int ctx_set_msg_cb(CtxObject *c, PyObject *v, void *x) {
    if (no_delete(v)) {
        return -1;
    }
    Py_CLEAR(c->msg_cb);
    if (v != NULL && v != Py_None) {
        if (!PyCallable_Check(v)) {
            PyErr_SetString(PyExc_TypeError, "not a callable object");
            return -1;
        }
        c->msg_cb = Py_NewRef(v);
    }
    return 0;
}

static PyObject *ctx_get_keylog(CtxObject *c, void *x) {
    return Py_NewRef(c->keylog ? c->keylog : Py_None);
}

static int ctx_set_keylog(CtxObject *c, PyObject *v, void *x) {
    if (no_delete(v)) {
        return -1;
    }
    Py_CLEAR(c->keylog);
    Py_CLEAR(c->keylog_path);
    if (v == Py_None) {
        return 0;
    }
    /* NSS's key log file, with OpenSSL's first line: */
    PyObject *b = NULL;
    if (!PyUnicode_FSConverter(v, &b)) {
        return -1;
    }
    FILE *f = fopen(PyBytes_AS_STRING(b), "a");
    if (f == NULL) {
        PyErr_SetFromErrnoWithFilenameObject(PyExc_OSError, v);
        Py_DECREF(b);
        return -1;
    }
    if (ftell(f) == 0) {
        fputs("# TLS secrets log file, generated by OpenSSL / Python\n", f);
    }
    fclose(f);
    c->keylog_path = b;
    c->keylog = Py_NewRef(v);
    return 0;
}

static PyMethodDef ctx_methods[] = {
    {"_wrap_socket", (PyCFunction)(void (*)(void))ctx_wrap_socket, METH_VARARGS | METH_KEYWORDS, NULL},
    {"_wrap_bio", (PyCFunction)(void (*)(void))ctx_wrap_bio, METH_VARARGS | METH_KEYWORDS, NULL},
    {"load_cert_chain", (PyCFunction)(void (*)(void))ctx_load_cert_chain, METH_VARARGS | METH_KEYWORDS, NULL},
    {"load_verify_locations", (PyCFunction)(void (*)(void))ctx_load_verify_locations,
     METH_VARARGS | METH_KEYWORDS, NULL},
    {"load_dh_params", (PyCFunction)ctx_load_dh_params, METH_O, NULL},
    {"set_default_verify_paths", (PyCFunction)ctx_set_default_verify_paths, METH_NOARGS, NULL},
    {"get_ca_certs", (PyCFunction)(void (*)(void))ctx_get_ca_certs, METH_VARARGS | METH_KEYWORDS, NULL},
    {"cert_store_stats", (PyCFunction)ctx_cert_store_stats, METH_NOARGS, NULL},
    {"session_stats", (PyCFunction)ctx_session_stats, METH_NOARGS, NULL},
    {"set_ciphers", (PyCFunction)ctx_set_ciphers, METH_VARARGS, NULL},
    {"get_ciphers", (PyCFunction)ctx_get_ciphers, METH_NOARGS, NULL},
    {"_set_alpn_protocols", (PyCFunction)ctx_set_alpn, METH_VARARGS, NULL},
    {"set_ecdh_curve", (PyCFunction)ctx_set_ecdh_curve, METH_O, NULL},
    {NULL, NULL, 0, NULL},
};

static PyGetSetDef ctx_getset[] = {
    {"check_hostname", (getter)ctx_get_check_hostname, (setter)ctx_set_check_hostname, NULL, NULL},
    {"_host_flags", (getter)ctx_get_host_flags, (setter)ctx_set_host_flags, NULL, NULL},
    {"minimum_version", (getter)ctx_get_min_version, (setter)ctx_set_min_version, NULL, NULL},
    {"maximum_version", (getter)ctx_get_max_version, (setter)ctx_set_max_version, NULL, NULL},
    {"keylog_filename", (getter)ctx_get_keylog, (setter)ctx_set_keylog, NULL, NULL},
    {"_msg_callback", (getter)ctx_get_msg_cb, (setter)ctx_set_msg_cb, NULL, NULL},
    {"options", (getter)ctx_get_options, (setter)ctx_set_options, NULL, NULL},
    {"post_handshake_auth", (getter)ctx_get_pha, (setter)ctx_set_pha, NULL, NULL},
    {"protocol", (getter)ctx_get_protocol, NULL, NULL, NULL},
    {"sni_callback", (getter)ctx_get_sni, (setter)ctx_set_sni, NULL, NULL},
    {"num_tickets", (getter)ctx_get_num_tickets, (setter)ctx_set_num_tickets, NULL, NULL},
    {"verify_flags", (getter)ctx_get_verify_flags, (setter)ctx_set_verify_flags, NULL, NULL},
    {"verify_mode", (getter)ctx_get_verify_mode, (setter)ctx_set_verify_mode, NULL, NULL},
    {"security_level", (getter)ctx_get_security_level, NULL, NULL, NULL},
    {NULL, NULL, NULL, NULL, NULL},
};

static PyTypeObject CtxType = {
    PyVarObject_HEAD_INIT(NULL, 0)
    .tp_name = "_ssl._SSLContext",
    .tp_basicsize = sizeof(CtxObject),
    .tp_dealloc = (destructor)ctx_dealloc,
    .tp_flags = Py_TPFLAGS_DEFAULT | Py_TPFLAGS_BASETYPE | Py_TPFLAGS_HAVE_GC,
    .tp_traverse = (traverseproc)ctx_traverse,
    .tp_clear = (inquiry)ctx_clear,
    .tp_methods = ctx_methods,
    .tp_getset = ctx_getset,
    .tp_new = ctx_new,
};

/* I/O */

static long long now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

/* The socket ready, or 0 when the timeout ran out: */
static int wait_fd(ConnObject *c, int write) {
    for (;;) {
        int ms = -1, r;
        if (c->timeout > 0) {
            long long left = c->deadline - now_ms();
            if (left <= 0) {
                return 0;
            }
            ms = left > INT_MAX ? INT_MAX : (int)left;
        }
        struct pollfd pfd = {c->fd, (short)(write ? POLLOUT : POLLIN), 0};
        Py_BEGIN_ALLOW_THREADS
        r = poll(&pfd, 1, ms);
        Py_END_ALLOW_THREADS
        if (r > 0) {
            return 1;
        }
        if (r == 0) {
            return 0;
        }
        if (errno != EINTR) {
            return 1;
        }
    }
}

static int want(ConnObject *c, int ret) {
    c->io_want = 1;
    return ret;
}

/* Mbed TLS's WANT_READ after a record without data (a ticket, a
   handshake message) means again: */
static int again(ConnObject *c, int ret) {
    if ((ret == MBEDTLS_ERR_SSL_WANT_READ || ret == MBEDTLS_ERR_SSL_WANT_WRITE) && !c->io_want) {
        return 1;
    }
    c->io_want = 0;
    return ret == MBEDTLS_ERR_SSL_RECEIVED_NEW_SESSION_TICKET;
}

static int f_send(void *p, const unsigned char *buf, size_t len) {
    ConnObject *c = p;
    if (c->out != NULL) {
        return bio_append(c->out, buf, len) < 0 ? MBEDTLS_ERR_SSL_ALLOC_FAILED : (int)len;
    }
    for (;;) {
        ssize_t n;
        int err;
        if (c->timeout < 0) {
            Py_BEGIN_ALLOW_THREADS
            n = send(c->fd, buf, len, MSG_NOSIGNAL);
            err = errno;
            Py_END_ALLOW_THREADS
        } else {
            n = send(c->fd, buf, len, MSG_NOSIGNAL);
            err = errno;
        }
        if (n >= 0) {
            return (int)n;
        }
        if (err == EINTR) {
            continue;
        }
        if (err == EAGAIN || err == EWOULDBLOCK) {
            if (c->timeout == 0) {
                return want(c, MBEDTLS_ERR_SSL_WANT_WRITE);
            }
            if (!wait_fd(c, 1)) {
                c->timed_out = 1;
                return want(c, MBEDTLS_ERR_SSL_WANT_WRITE);
            }
            continue;
        }
        c->io_errno = err;
        return ERR_IO;
    }
}

static int f_recv(void *p, unsigned char *buf, size_t len) {
    ConnObject *c = p;
    if (c->in != NULL) {
        if (c->in->len == 0) {
            return c->in->eof ? 0 : want(c, MBEDTLS_ERR_SSL_WANT_READ);
        }
        return (int)bio_take(c->in, buf, len);
    }
    for (;;) {
        ssize_t n;
        int err;
        if (c->timeout < 0) {
            Py_BEGIN_ALLOW_THREADS
            n = recv(c->fd, buf, len, 0);
            err = errno;
            Py_END_ALLOW_THREADS
        } else {
            n = recv(c->fd, buf, len, 0);
            err = errno;
        }
        if (n >= 0) {
            return (int)n;
        }
        if (err == EINTR) {
            continue;
        }
        if (err == EAGAIN || err == EWOULDBLOCK) {
            if (c->timeout == 0) {
                return want(c, MBEDTLS_ERR_SSL_WANT_READ);
            }
            if (!wait_fd(c, 0)) {
                c->timed_out = 1;
                return want(c, MBEDTLS_ERR_SSL_WANT_READ);
            }
            continue;
        }
        c->io_errno = err;
        return ERR_IO;
    }
}

/* The socket's descriptor and timeout before each operation: */
static int begin_io(ConnObject *c) {
    c->timed_out = 0;
    c->io_errno = 0;
    if (c->in != NULL) {
        return 0;
    }
    PyObject *sock;
    if (PyWeakref_GetRef(c->sock_ref, &sock) <= 0) {
        if (!PyErr_Occurred()) {
            raise_error(SSLError, E_NO_SOCKET, NULL, NULL, "Underlying socket connection gone");
        }
        return -1;
    }
    int fd = PyObject_AsFileDescriptor(sock);
    if (fd < 0) {
        Py_DECREF(sock);
        PyErr_Clear();
        raise_error(SSLError, E_NO_SOCKET, NULL, NULL, "Underlying socket has been closed.");
        return -1;
    }
    PyObject *t = PyObject_CallMethod(sock, "gettimeout", NULL);
    Py_DECREF(sock);
    if (t == NULL) {
        return -1;
    }
    double timeout = -1;
    if (t != Py_None) {
        timeout = PyFloat_AsDouble(t);
        if (timeout == -1 && PyErr_Occurred()) {
            Py_DECREF(t);
            return -1;
        }
    }
    Py_DECREF(t);
    c->fd = fd;
    c->timeout = timeout;
    c->deadline = timeout > 0 ? now_ms() + (long long)(timeout * 1000) : 0;
    return 0;
}

/* HANDSHAKE */

/* SHA-256 of distrusted SubjectPublicKeyInfos, CPython's list: */
static const unsigned char distrusted[][32] = {
    /* CN=EM OV TLS CA - G3B,O=eMudhra BV,C=NL */
    {0x43, 0xbf, 0xfa, 0x19, 0xd6, 0xef, 0x65, 0x14, 0x51, 0xf6, 0x84, 0x1e, 0x01, 0x99, 0x31, 0xe9,
     0x6f, 0x6f, 0x2e, 0xae, 0xff, 0x28, 0xab, 0x4b, 0x6f, 0x1c, 0xe4, 0x57, 0x6d, 0xe2, 0x71, 0x7b},
    /* CN=EM DV TLS CA - G3C,O=eMudhra Inc,C=US */
    {0x49, 0xdd, 0x35, 0x3d, 0xc2, 0xb9, 0x19, 0xa3, 0x77, 0x06, 0x45, 0x11, 0x7d, 0x0e, 0x60, 0xc1,
     0x61, 0x15, 0xe7, 0xd1, 0xbc, 0x25, 0x9e, 0xef, 0xe7, 0x34, 0xb0, 0x0e, 0xa4, 0x34, 0xfe, 0x5f},
    /* CN=EM EV TLS CA - G3C,O=eMudhra Inc,C=US */
    {0x5c, 0x06, 0x60, 0xa2, 0xb1, 0x64, 0x91, 0x0d, 0x8f, 0xf5, 0x89, 0xc1, 0x8e, 0x14, 0x55, 0x2e,
     0x9e, 0x0e, 0xc2, 0x37, 0xdc, 0xef, 0xe2, 0xcb, 0x73, 0x6d, 0x41, 0xa4, 0x81, 0x1f, 0x81, 0xa0},
    /* CN=EM OV TLS CA - G3C,O=eMudhra Inc,C=US */
    {0x63, 0xec, 0xef, 0xee, 0x43, 0x1d, 0x49, 0x52, 0x3b, 0xc1, 0x13, 0x6c, 0x4e, 0x72, 0xd0, 0x20,
     0x6a, 0x47, 0x70, 0x86, 0xca, 0xf6, 0x06, 0xcd, 0x5c, 0xf0, 0x25, 0x68, 0x6c, 0x10, 0x9c, 0xf8},
    /* CN=EM OV CS CA - G3C,O=eMudhra Inc,C=US */
    {0x92, 0xc0, 0x63, 0xd6, 0x7e, 0x8f, 0x14, 0xdb, 0x71, 0xd2, 0x88, 0xe1, 0x12, 0x66, 0xff, 0xda,
     0xf6, 0x9c, 0xbf, 0x11, 0x5f, 0x7b, 0xab, 0x14, 0xf3, 0xbc, 0x2f, 0x68, 0xd2, 0x5e, 0x0e, 0x30},
    /* CN=EM EV TLS CA - G3B,O=eMudhra BV,C=NL */
    {0xe0, 0x25, 0x4c, 0x7f, 0xcd, 0xc2, 0x65, 0xe2, 0xf0, 0xf8, 0xa4, 0x28, 0xda, 0xbb, 0x75, 0xab,
     0x4a, 0xe0, 0x39, 0xb4, 0x87, 0x2d, 0x62, 0xf5, 0xee, 0x57, 0xf0, 0x87, 0x7d, 0x5a, 0x8a, 0x41},
    /* CN=EM DV TLS CA - G3B,O=eMudhra BV,C=NL */
    {0xeb, 0xed, 0x64, 0x75, 0xc2, 0xc2, 0xd8, 0x0f, 0xcb, 0x19, 0x9f, 0x3f, 0xe8, 0xdd, 0x6e, 0x6b,
     0x3c, 0xe6, 0x0b, 0x77, 0xeb, 0x15, 0xd4, 0xe4, 0x2c, 0x3d, 0xec, 0x0c, 0x6f, 0x5b, 0x51, 0x05},
    /* CN=EM OV CS CA - G3B,O=eMudhra BV,C=NL */
    {0xec, 0x4f, 0xfa, 0x1a, 0xd0, 0xac, 0x88, 0x08, 0x13, 0x14, 0xb7, 0xaa, 0xff, 0xef, 0x6a, 0x91,
     0xf9, 0x7c, 0xd5, 0x72, 0x91, 0xbb, 0x5b, 0xa6, 0x86, 0xc5, 0x41, 0x5f, 0x5e, 0xb4, 0xf6, 0xb6},
};

static int is_distrusted(const mbedtls_x509_crt *crt) {
    unsigned char d[32];
    size_t n = 0;
    if (psa_hash_compute(PSA_ALG_SHA_256, crt->pk_raw.p, crt->pk_raw.len, d, sizeof(d), &n) !=
        PSA_SUCCESS) {
        return 1;
    }
    for (size_t i = 0; i < sizeof(distrusted) / sizeof(distrusted[0]); i++) {
        if (memcmp(d, distrusted[i], 32) == 0) {
            return 1;
        }
    }
    return 0;
}

static void keylog_cb(void *p, mbedtls_ssl_key_export_type type, const unsigned char *secret,
                      size_t len, const unsigned char client_random[32],
                      const unsigned char server_random[32], mbedtls_tls_prf_types prf) {
    ConnObject *c = p;
    const char *label;
    switch (type) {
    case MBEDTLS_SSL_KEY_EXPORT_TLS12_MASTER_SECRET:
        label = "CLIENT_RANDOM";
        break;
    case MBEDTLS_SSL_KEY_EXPORT_TLS1_3_CLIENT_HANDSHAKE_TRAFFIC_SECRET:
        label = "CLIENT_HANDSHAKE_TRAFFIC_SECRET";
        break;
    case MBEDTLS_SSL_KEY_EXPORT_TLS1_3_SERVER_HANDSHAKE_TRAFFIC_SECRET:
        label = "SERVER_HANDSHAKE_TRAFFIC_SECRET";
        break;
    case MBEDTLS_SSL_KEY_EXPORT_TLS1_3_CLIENT_APPLICATION_TRAFFIC_SECRET:
        label = "CLIENT_TRAFFIC_SECRET_0";
        break;
    case MBEDTLS_SSL_KEY_EXPORT_TLS1_3_SERVER_APPLICATION_TRAFFIC_SECRET:
        label = "SERVER_TRAFFIC_SECRET_0";
        break;
    default:
        return;
    }
    PyObject *file = c->ctx->keylog_path;
    FILE *f = file != NULL ? fopen(PyBytes_AS_STRING(file), "a") : NULL;
    if (f == NULL) {
        return;
    }
    fprintf(f, "%s ", label);
    for (int i = 0; i < 32; i++) {
        fprintf(f, "%02x", client_random[i]);
    }
    fputc(' ', f);
    for (size_t i = 0; i < len; i++) {
        fprintf(f, "%02x", secret[i]);
    }
    fputc('\n', f);
    fclose(f);
}

static int verify_cb(void *p, mbedtls_x509_crt *crt, int depth, uint32_t *flags) {
    ConnObject *c = p;
    c->verify_called = 1;
    if (*flags == 0 && is_distrusted(crt)) {
        c->rejected = 1;
        *flags |= MBEDTLS_X509_BADCERT_OTHER;
    }
    if (depth == 0) {
        if (!c->check_hostname) {
            *flags &= ~(uint32_t)MBEDTLS_X509_BADCERT_CN_MISMATCH;
        } else if (c->ip_len) {
            /* No SNI for addresses; the address in subjectAltName: */
            int ok = 0;
            for (const mbedtls_x509_sequence *s = &crt->subject_alt_names; s && s->buf.p; s = s->next) {
                if ((s->buf.tag & MBEDTLS_ASN1_TAG_VALUE_MASK) == MBEDTLS_X509_SAN_IP_ADDRESS &&
                    s->buf.len == (size_t)c->ip_len && memcmp(s->buf.p, c->ip, s->buf.len) == 0) {
                    ok = 1;
                }
            }
            if (!ok) {
                *flags |= MBEDTLS_X509_BADCERT_CN_MISMATCH;
            }
        } else if ((c->host_flags & HF_NEVER_CHECK_SUBJECT) &&
                   !mbedtls_x509_crt_has_ext_type(crt, MBEDTLS_X509_EXT_SUBJECT_ALT_NAME)) {
            *flags |= MBEDTLS_X509_BADCERT_CN_MISMATCH;
        }
    }
    if (depth >= 0 && depth < MAX_CHAIN) {
        unsigned char *der = PyMem_Malloc(crt->raw.len);
        if (der != NULL) {
            memcpy(der, crt->raw.p, crt->raw.len);
            PyMem_Free(c->chain[depth]);
            c->chain[depth] = der;
            c->chain_len[depth] = crt->raw.len;
            if (depth + 1 > c->chain_n) {
                c->chain_n = depth + 1;
            }
        }
    }
    return 0;
}

static int sni_cb(void *p, mbedtls_ssl_context *ssl, const unsigned char *name, size_t len) {
    ConnObject *c = p;
    PyObject *cb = c->ctx->sni_cb;
    if (cb == NULL) {
        return 0;
    }
    Py_INCREF(cb);
    PyObject *owner = NULL;
    if (c->owner_ref == NULL) {
        owner = Py_NewRef((PyObject *)c);
    } else if (PyWeakref_GetRef(c->owner_ref, &owner) <= 0) {
        /* Its SSLSocket or SSLObject is gone: */
        PyErr_Clear();
        Py_DECREF(cb);
        return -1;
    }
    int ret = -1;
    PyObject *servername = PyUnicode_DecodeASCII((const char *)name, (Py_ssize_t)len, "strict");
    if (servername == NULL) {
        PyErr_WriteUnraisable(cb);
    } else {
        PyObject *ctx = Py_NewRef((PyObject *)c->ctx);
        c->in_sni = 1;
        PyObject *r = PyObject_CallFunctionObjArgs(cb, owner, servername, ctx, NULL);
        c->in_sni = 0;
        Py_DECREF(ctx);
        if (r == NULL) {
            PyErr_WriteUnraisable(cb);
        } else if (r == Py_None) {
            ret = 0;
        } else if (PyLong_AsLong(r) == -1 && PyErr_Occurred()) {
            PyErr_WriteUnraisable(cb);
        }
        Py_XDECREF(r);
        Py_DECREF(servername);
    }
    Py_DECREF(owner);
    Py_DECREF(cb);
    return ret;
}

static void count(ConnObject *c, int good) {
    if (c->server_side) {
        if (good) {
            c->ctx->accepts_good++;
        } else {
            c->ctx->accepts++;
        }
    } else if (good) {
        c->ctx->connects_good++;
    } else {
        c->ctx->connects++;
    }
}

/* 0 when done, an Mbed TLS error, or ERR_PY: */
static int handshake(ConnObject *c) {
    if (c->handshake_done) {
        return 0;
    }
    if (!c->hs_started) {
        c->hs_started = 1;
        count(c, 0);
    }
    int ret;
    c->io_want = 0;
    do {
        ret = mbedtls_ssl_handshake(&c->ssl);
    } while (again(c, ret));
    if (ret != 0) {
        return ret;
    }
    c->handshake_done = 1;
    /* CERT_OPTIONAL: a client's certificate, if sent, must be good: */
    if (c->server_side && c->verify_mode == CERT_OPTIONAL &&
        mbedtls_ssl_get_peer_cert(&c->ssl) != NULL) {
        uint32_t flags = mbedtls_ssl_get_verify_result(&c->ssl);
        if (flags != 0) {
            mbedtls_ssl_send_alert_message(&c->ssl, MBEDTLS_SSL_ALERT_LEVEL_FATAL,
                                           MBEDTLS_SSL_ALERT_MSG_BAD_CERT);
            raise_verify(c, flags);
            return ERR_PY;
        }
    }
    count(c, 1);
    return 0;
}

/* SSL SOCKET */

/* Versions from the context: the lowest and highest, 0 if none: */
static void versions(CtxObject *ctx, uint64_t options, int *lo, int *hi) {
    int a = ctx->min_version < V_TLS1_2 ? V_TLS1_2 : ctx->min_version;
    int b = ctx->max_version == 0 ? V_TLS1_3 : ctx->max_version;
    if (b > V_TLS1_3) {
        b = V_TLS1_3;
    }
    if ((options & OP_NO_TLSv1_2) && a < V_TLS1_3) {
        a = V_TLS1_3;
    }
    if ((options & OP_NO_TLSv1_3) && b > V_TLS1_2) {
        b = V_TLS1_2;
    }
    if (a > b) {
        a = b = 0;
    }
    *lo = a;
    *hi = b;
}

static int authmode(int server_side, int verify_mode) {
    if (verify_mode == CERT_NONE) {
        return MBEDTLS_SSL_VERIFY_NONE;
    }
    if (server_side && verify_mode == CERT_OPTIONAL) {
        return MBEDTLS_SSL_VERIFY_OPTIONAL;
    }
    return MBEDTLS_SSL_VERIFY_REQUIRED;
}

static int conn_set_session(ConnObject *c, PyObject *v, void *x);

static PyObject *new_conn(CtxObject *ctx, int server_side, PyObject *hostname,
                          PyObject *owner, PyObject *session, PyObject *sock,
                          BioObject *in, BioObject *out) {
    if (server_side && ctx->protocol == P_TLS_CLIENT) {
        PyErr_SetString(PyExc_ValueError, "Cannot create a server socket with a PROTOCOL_TLS_CLIENT context");
        return NULL;
    }
    if (!server_side && ctx->protocol == P_TLS_SERVER) {
        PyErr_SetString(PyExc_ValueError, "Cannot create a client socket with a PROTOCOL_TLS_SERVER context");
        return NULL;
    }
    PyObject *host = NULL;
    if (hostname != Py_None) {
        if (PyUnicode_Check(hostname)) {
            host = PyUnicode_AsASCIIString(hostname);
        } else if (PyBytes_Check(hostname) || PyByteArray_Check(hostname)) {
            host = PyBytes_FromObject(hostname);
        } else {
            PyErr_SetString(PyExc_TypeError, "server_hostname must be str or None");
            return NULL;
        }
        if (host == NULL) {
            return NULL;
        }
        const char *h = PyBytes_AS_STRING(host);
        if (strlen(h) != (size_t)PyBytes_GET_SIZE(host)) {
            Py_DECREF(host);
            PyErr_SetString(PyExc_TypeError, "server_hostname must not contain null characters");
            return NULL;
        }
        if (h[0] == '\0' || h[0] == '.') {
            Py_DECREF(host);
            PyErr_SetString(PyExc_ValueError,
                            "server_hostname cannot be an empty string or start with a leading dot.");
            return NULL;
        }
    }
    int lo, hi;
    versions(ctx, ctx->options, &lo, &hi);
    if (lo == 0) {
        Py_XDECREF(host);
        return raise_error(SSLError, E_SSL, "SSL", "NO_PROTOCOLS_AVAILABLE", "no protocols available");
    }
    ConnObject *c = PyObject_GC_New(ConnObject, &ConnType);
    if (c == NULL) {
        Py_XDECREF(host);
        return NULL;
    }
    memset((char *)c + sizeof(PyObject), 0, sizeof(ConnObject) - sizeof(PyObject));
    mbedtls_ssl_init(&c->ssl);
    mbedtls_ssl_config_init(&c->conf);
    c->ctx = (CtxObject *)Py_NewRef((PyObject *)ctx);
    c->conf_ctx = (CtxObject *)Py_NewRef((PyObject *)ctx);
    c->server_side = server_side;
    c->verify_mode = ctx->verify_mode;
    c->check_hostname = ctx->check_hostname;
    c->host_flags = ctx->host_flags;
    c->options = ctx->options;
    c->fd = -1;
    c->server_hostname = Py_NewRef(Py_None);
    if (host != NULL) {
        Py_SETREF(c->server_hostname, PyUnicode_FromString(PyBytes_AS_STRING(host)));
    }
    if (in != NULL) {
        c->in = (BioObject *)Py_NewRef((PyObject *)in);
        c->out = (BioObject *)Py_NewRef((PyObject *)out);
    } else if ((c->sock_ref = PyWeakref_NewRef(sock, NULL)) == NULL) {
        goto fail;
    }
    PyObject_GC_Track(c);
    if (c->server_hostname == NULL) {
        goto fail;
    }
    if (owner != Py_None && (c->owner_ref = PyWeakref_NewRef(owner, NULL)) == NULL) {
        goto fail;
    }

    int ret = mbedtls_ssl_config_defaults(&c->conf, server_side ? MBEDTLS_SSL_IS_SERVER : MBEDTLS_SSL_IS_CLIENT,
                                          MBEDTLS_SSL_TRANSPORT_STREAM, MBEDTLS_SSL_PRESET_DEFAULT);
    if (ret != 0) {
        raise_mbed(NULL, ret);
        goto fail;
    }
    mbedtls_ssl_conf_min_tls_version(&c->conf, (mbedtls_ssl_protocol_version)lo);
    mbedtls_ssl_conf_max_tls_version(&c->conf, (mbedtls_ssl_protocol_version)hi);
    mbedtls_ssl_conf_authmode(&c->conf, authmode(server_side, c->verify_mode));
    load_capaths(ctx);
    mbedtls_ssl_conf_ca_chain(&c->conf, &ctx->ca, NULL);
    mbedtls_ssl_conf_verify(&c->conf, verify_cb, c);
    for (keypair *k = ctx->own; k != NULL; k = k->next) {
        if (k->active && (ret = mbedtls_ssl_conf_own_cert(&c->conf, &k->crt, &k->pk)) != 0) {
            raise_mbed(NULL, ret);
            goto fail;
        }
    }
    size_t n = 0;
    while (ctx->suites[n]) {
        n++;
    }
    if ((c->suites = PyMem_Calloc(n + 1, sizeof(int))) == NULL) {
        PyErr_NoMemory();
        goto fail;
    }
    memcpy(c->suites, ctx->suites, n * sizeof(int));
    mbedtls_ssl_conf_ciphersuites(&c->conf, c->suites);
    if (ctx->group != 0) {
        c->groups[0] = ctx->group;
        c->groups[1] = MBEDTLS_SSL_IANA_TLS_GROUP_NONE;
        mbedtls_ssl_conf_groups(&c->conf, c->groups);
    }
    if (ctx->alpn_len > 0) {
        /* Length-prefixed names as NUL-terminated strings: */
        size_t count_ = 0;
        for (Py_ssize_t i = 0; i < ctx->alpn_len; i += 1 + ctx->alpn[i]) {
            count_++;
        }
        c->alpn_buf = PyMem_Malloc((size_t)ctx->alpn_len + 1);
        c->alpn_list = PyMem_Calloc(count_ + 1, sizeof(char *));
        if (c->alpn_buf == NULL || c->alpn_list == NULL) {
            PyErr_NoMemory();
            goto fail;
        }
        size_t k = 0;
        for (Py_ssize_t i = 0; i < ctx->alpn_len; i += 1 + ctx->alpn[i]) {
            size_t l = ctx->alpn[i];
            if (i + 1 + (Py_ssize_t)l > ctx->alpn_len) {
                break;
            }
            memcpy(c->alpn_buf + i, ctx->alpn + i + 1, l);
            c->alpn_buf[i + l] = '\0';
            c->alpn_list[k++] = c->alpn_buf + i;
        }
        if ((ret = mbedtls_ssl_conf_alpn_protocols(&c->conf, c->alpn_list)) != 0) {
            raise_mbed(NULL, ret);
            goto fail;
        }
    }
    if (server_side) {
        mbedtls_ssl_conf_sni(&c->conf, sni_cb, c);
    } else if (c->options & OP_NO_TICKET) {
        mbedtls_ssl_conf_session_tickets(&c->conf, MBEDTLS_SSL_SESSION_TICKETS_DISABLED);
    }
    if ((ret = mbedtls_ssl_setup(&c->ssl, &c->conf)) != 0) {
        raise_mbed(NULL, ret);
        goto fail;
    }
    mbedtls_ssl_set_bio(&c->ssl, c, f_send, f_recv, NULL);
    mbedtls_ssl_set_export_keys_cb(&c->ssl, keylog_cb, c);
    if (!server_side) {
        const char *h = host != NULL ? PyBytes_AS_STRING(host) : NULL;
        if (h != NULL && inet_pton(AF_INET, h, c->ip) == 1) {
            c->ip_len = 4;
        }
#ifdef AF_INET6
        else if (h != NULL && strchr(h, ':') != NULL && inet_pton(AF_INET6, h, c->ip) == 1) {
            c->ip_len = 16;
        }
#endif
        ret = mbedtls_ssl_set_hostname(&c->ssl, c->ip_len ? NULL : h);
        if (ret != 0) {
            raise_mbed(NULL, ret);
            goto fail;
        }
    }
    if (session != Py_None && conn_set_session(c, session, NULL) < 0) {
        goto fail;
    }
    Py_XDECREF(host);
    return (PyObject *)c;
fail:
    Py_XDECREF(host);
    Py_DECREF(c);
    return NULL;
}

static int conn_traverse(ConnObject *c, visitproc visit, void *arg) {
    Py_VISIT(c->ctx);
    Py_VISIT(c->conf_ctx);
    Py_VISIT(c->in);
    Py_VISIT(c->out);
    Py_VISIT(c->session_obj);
    return 0;
}

static int conn_clear(ConnObject *c) {
    Py_CLEAR(c->session_obj);
    return 0;
}

static void conn_dealloc(ConnObject *c) {
    PyObject_GC_UnTrack(c);
    mbedtls_ssl_free(&c->ssl);
    mbedtls_ssl_config_free(&c->conf);
    for (int i = 0; i < MAX_CHAIN; i++) {
        PyMem_Free(c->chain[i]);
    }
    PyMem_Free(c->suites);
    PyMem_Free(c->alpn_list);
    PyMem_Free(c->alpn_buf);
    Py_XDECREF(c->ctx);
    Py_XDECREF(c->conf_ctx);
    Py_XDECREF(c->in);
    Py_XDECREF(c->out);
    Py_XDECREF(c->sock_ref);
    Py_XDECREF(c->owner_ref);
    Py_XDECREF(c->server_hostname);
    Py_XDECREF(c->session_obj);
    PyObject_GC_Del(c);
}

static PyObject *conn_do_handshake(ConnObject *c, PyObject *unused) {
    if (begin_io(c) < 0) {
        return NULL;
    }
    int ret = handshake(c);
    if (ret != 0) {
        return raise_io(c, ret, "handshake");
    }
    Py_RETURN_NONE;
}

static PyObject *conn_read(ConnObject *c, PyObject *args) {
    Py_ssize_t len;
    Py_buffer buf = {0};
    int have = 0;
    if (!PyArg_ParseTuple(args, "n|w*:read", &len, &buf)) {
        return NULL;
    }
    have = buf.buf != NULL;
    PyObject *bytes = NULL;
    unsigned char *dest;
    if (have) {
        if (len <= 0 || len > buf.len) {
            len = buf.len;
        }
        dest = buf.buf;
    } else {
        if (len < 0) {
            PyErr_SetString(PyExc_ValueError, "size should not be negative");
            return NULL;
        }
        if ((bytes = PyBytes_FromStringAndSize(NULL, len)) == NULL) {
            return NULL;
        }
        dest = (unsigned char *)PyBytes_AS_STRING(bytes);
    }
    int got = 0, ret = 0;
    if (len == 0) {
        goto done;
    }
    if (c->peer_closed) {
        goto closed;
    }
    if (begin_io(c) < 0) {
        goto fail;
    }
    if ((ret = handshake(c)) != 0) {
        raise_io(c, ret, "read");
        goto fail;
    }
    if (len > INT_MAX) {
        len = INT_MAX;
    }
    c->io_want = 0;
    do {
        ret = mbedtls_ssl_read(&c->ssl, dest, (size_t)len);
    } while (again(c, ret));
    if (ret > 0) {
        got = ret;
    } else if (ret == MBEDTLS_ERR_SSL_PEER_CLOSE_NOTIFY ||
               ((ret == 0 || ret == MBEDTLS_ERR_SSL_CONN_EOF) && (c->options & OP_IGNORE_UNEXPECTED_EOF))) {
        c->peer_closed = 1;
        goto closed;
    } else {
        raise_io(c, ret, "read");
        goto fail;
    }
done:
    if (have) {
        PyBuffer_Release(&buf);
        return PyLong_FromLong(got);
    }
    if (got != len && _PyBytes_Resize(&bytes, got) < 0) {
        return NULL;
    }
    return bytes;
closed:
    /* As OpenSSL: b"" after the peer's close_notify, an error after both: */
    if (!c->close_sent) {
        goto done;
    }
    raise_io(c, MBEDTLS_ERR_SSL_PEER_CLOSE_NOTIFY, "read");
fail:
    if (have) {
        PyBuffer_Release(&buf);
    }
    Py_XDECREF(bytes);
    return NULL;
}

static PyObject *conn_write(ConnObject *c, PyObject *args) {
    Py_buffer b;
    if (!PyArg_ParseTuple(args, "y*:write", &b)) {
        return NULL;
    }
    if (b.len > INT_MAX) {
        PyBuffer_Release(&b);
        return PyErr_Format(PyExc_OverflowError, "string longer than %d bytes", INT_MAX);
    }
    size_t done = 0, len = (size_t)b.len;
    const unsigned char *p = b.buf;
    if (c->close_sent) {
        PyBuffer_Release(&b);
        return raise_error(SSLError, E_SSL, "SSL", "PROTOCOL_IS_SHUTDOWN", "protocol is shutdown");
    }
    if (begin_io(c) < 0) {
        PyBuffer_Release(&b);
        return NULL;
    }
    int ret = handshake(c);
    if (ret != 0) {
        PyBuffer_Release(&b);
        return raise_io(c, ret, "write");
    }
    /* Record by record; after a part, a later retry starts with the
       record Mbed TLS keeps: */
    c->io_want = 0;
    while (done < len) {
        ret = mbedtls_ssl_write(&c->ssl, p + done, len - done);
        if (ret > 0) {
            done += (size_t)ret;
            continue;
        }
        if (again(c, ret)) {
            continue;
        }
        if (done > 0 && !c->timed_out &&
            (ret == MBEDTLS_ERR_SSL_WANT_WRITE || ret == MBEDTLS_ERR_SSL_WANT_READ)) {
            break;
        }
        PyBuffer_Release(&b);
        return raise_io(c, ret, "write");
    }
    PyBuffer_Release(&b);
    return PyLong_FromSize_t(done);
}

static PyObject *conn_pending(ConnObject *c, PyObject *unused) {
    return PyLong_FromSize_t(mbedtls_ssl_get_bytes_avail(&c->ssl));
}

static PyObject *conn_shutdown(ConnObject *c, PyObject *unused) {
    if (begin_io(c) < 0) {
        return NULL;
    }
    if (c->handshake_done) {
        int ret;
        c->io_want = 0;
        if (!c->close_sent) {
            do {
                ret = mbedtls_ssl_close_notify(&c->ssl);
            } while (again(c, ret));
            if (ret != 0) {
                return raise_io(c, ret, "write");
            }
            c->close_sent = 1;
        }
        /* The peer's close_notify; data before it is dropped: */
        while (!c->peer_closed) {
            unsigned char tmp[1024];
            ret = mbedtls_ssl_read(&c->ssl, tmp, sizeof(tmp));
            if (ret > 0 || again(c, ret)) {
                continue;
            }
            if (ret == MBEDTLS_ERR_SSL_PEER_CLOSE_NOTIFY || ret == 0 || ret == MBEDTLS_ERR_SSL_CONN_EOF) {
                c->peer_closed = 1;
                break;
            }
            return raise_io(c, ret, "read");
        }
    }
    if (c->sock_ref != NULL) {
        PyObject *sock;
        if (PyWeakref_GetRef(c->sock_ref, &sock) > 0) {
            return sock;
        }
    }
    Py_RETURN_NONE;
}

static PyObject *conn_getpeercert(ConnObject *c, PyObject *args) {
    int binary = 0;
    if (!PyArg_ParseTuple(args, "|p:getpeercert", &binary)) {
        return NULL;
    }
    if (!c->handshake_done) {
        PyErr_SetString(PyExc_ValueError, "handshake not done yet");
        return NULL;
    }
    const mbedtls_x509_crt *crt = mbedtls_ssl_get_peer_cert(&c->ssl);
    if (crt == NULL || crt->raw.len == 0) {
        Py_RETURN_NONE;
    }
    if (binary) {
        return PyBytes_FromStringAndSize((const char *)crt->raw.p, (Py_ssize_t)crt->raw.len);
    }
    if (c->ctx->verify_mode == CERT_NONE) {
        return PyDict_New();
    }
    return cert_dict(crt);
}

static PyObject *chain_list(unsigned char **der, size_t *len, int n,
                            const mbedtls_x509_crt *crt) {
    PyObject *list = PyList_New(0);
    if (list == NULL) {
        return NULL;
    }
    for (int i = 0; der ? i < n : crt != NULL && crt->raw.len != 0; i++) {
        PyObject *x = der ? (der[i] ? new_cert(der[i], len[i]) : NULL) : new_cert(crt->raw.p, crt->raw.len);
        if (der == NULL) {
            crt = crt->next;
        }
        if (x == NULL && der != NULL && der[i] == NULL) {
            continue;
        }
        if (x == NULL || PyList_Append(list, x) < 0) {
            Py_XDECREF(x);
            Py_DECREF(list);
            return NULL;
        }
        Py_DECREF(x);
    }
    return list;
}

static PyObject *conn_get_verified_chain(ConnObject *c, PyObject *unused) {
    if (c->chain_n == 0) {
        Py_RETURN_NONE;
    }
    return chain_list(c->chain, c->chain_len, c->chain_n, NULL);
}

static PyObject *conn_get_unverified_chain(ConnObject *c, PyObject *unused) {
    const mbedtls_x509_crt *crt = mbedtls_ssl_get_peer_cert(&c->ssl);
    if (crt == NULL || crt->raw.len == 0) {
        Py_RETURN_NONE;
    }
    return chain_list(NULL, NULL, 0, crt);
}

static PyObject *conn_cipher(ConnObject *c, PyObject *unused) {
    if (!c->handshake_done) {
        Py_RETURN_NONE;
    }
    return suite_tuple(mbedtls_ssl_get_ciphersuite_id_from_ssl(&c->ssl));
}

static PyObject *conn_shared_ciphers(ConnObject *c, PyObject *unused) {
    if (!c->handshake_done || !c->server_side) {
        Py_RETURN_NONE;
    }
    PyObject *list = PyList_New(0);
    PyObject *t = suite_tuple(mbedtls_ssl_get_ciphersuite_id_from_ssl(&c->ssl));
    if (list == NULL || t == NULL || PyList_Append(list, t) < 0) {
        Py_XDECREF(list);
        Py_XDECREF(t);
        return NULL;
    }
    Py_DECREF(t);
    return list;
}

static PyObject *conn_version(ConnObject *c, PyObject *unused) {
    if (!c->handshake_done) {
        Py_RETURN_NONE;
    }
    return PyUnicode_FromString(mbedtls_ssl_get_version(&c->ssl));
}

static PyObject *conn_alpn(ConnObject *c, PyObject *unused) {
    const char *p = mbedtls_ssl_get_alpn_protocol(&c->ssl);
    if (p == NULL) {
        Py_RETURN_NONE;
    }
    return PyUnicode_FromString(p);
}

static PyObject *conn_compression(ConnObject *c, PyObject *unused) {
    Py_RETURN_NONE;
}

static PyObject *conn_channel_binding(ConnObject *c, PyObject *args, PyObject *kw) {
    static char *kwlist[] = {"cb_type", NULL};
    const char *type = "tls-unique";
    if (!PyArg_ParseTupleAndKeywords(args, kw, "|s:get_channel_binding", kwlist, &type)) {
        return NULL;
    }
    if (strcmp(type, "tls-unique") != 0) {
        return PyErr_Format(PyExc_ValueError, "'%s' channel binding type not implemented", type);
    }
    /* Mbed TLS keeps no Finished messages: */
    Py_RETURN_NONE;
}

static PyObject *conn_verify_pha(ConnObject *c, PyObject *unused) {
    PyErr_SetString(PyExc_NotImplementedError,
                    "Post-handshake auth is not supported by your OpenSSL version.");
    return NULL;
}

static PyObject *conn_get_context(ConnObject *c, void *x) {
    return Py_NewRef((PyObject *)c->ctx);
}

static int conn_set_context(ConnObject *c, PyObject *v, void *x) {
    if (no_delete(v)) {
        return -1;
    }
    if (!PyObject_TypeCheck(v, &CtxType)) {
        PyErr_SetString(PyExc_TypeError, "The value must be a SSLContext");
        return -1;
    }
    CtxObject *n = (CtxObject *)v;
    Py_SETREF(c->ctx, (CtxObject *)Py_NewRef(v));
    /* In the SNI callback: this context's certificates from now on: */
    if (c->in_sni) {
        for (keypair *k = n->own; k != NULL; k = k->next) {
            if (k->active) {
                mbedtls_ssl_set_hs_own_cert(&c->ssl, &k->crt, &k->pk);
            }
        }
        mbedtls_ssl_set_hs_ca_chain(&c->ssl, &n->ca, NULL);
        mbedtls_ssl_set_hs_authmode(&c->ssl, authmode(c->server_side, n->verify_mode));
        c->verify_mode = n->verify_mode;
    }
    return 0;
}

static PyObject *conn_get_server_side(ConnObject *c, void *x) {
    return PyBool_FromLong(c->server_side);
}

static PyObject *conn_get_server_hostname(ConnObject *c, void *x) {
    return Py_NewRef(c->server_hostname);
}

static PyObject *conn_get_owner(ConnObject *c, void *x) {
    PyObject *o;
    if (c->owner_ref == NULL || PyWeakref_GetRef(c->owner_ref, &o) <= 0) {
        PyErr_Clear();
        Py_RETURN_NONE;
    }
    return o;
}

static int conn_set_owner(ConnObject *c, PyObject *v, void *x) {
    if (no_delete(v)) {
        return -1;
    }
    Py_CLEAR(c->owner_ref);
    if (v != NULL && v != Py_None && (c->owner_ref = PyWeakref_NewRef(v, NULL)) == NULL) {
        return -1;
    }
    return 0;
}

static PyObject *conn_get_session(ConnObject *c, void *x) {
    if (c->session_obj != NULL) {
        return Py_NewRef(c->session_obj);
    }
    if (c->server_side || !c->handshake_done) {
        Py_RETURN_NONE;
    }
    SessObject *s = PyObject_New(SessObject, &SessType);
    if (s == NULL) {
        return NULL;
    }
    mbedtls_ssl_session_init(&s->s);
    s->ctx = Py_NewRef((PyObject *)c->ctx);
    if (mbedtls_ssl_get_session(&c->ssl, &s->s) != 0) {
        Py_DECREF(s);
        Py_RETURN_NONE;
    }
    c->session_obj = (PyObject *)s;
    return Py_NewRef(c->session_obj);
}

static int conn_set_session(ConnObject *c, PyObject *v, void *x) {
    if (no_delete(v)) {
        return -1;
    }
    if (!PyObject_TypeCheck(v, &SessType)) {
        PyErr_SetString(PyExc_TypeError, "Value is not a SSLSession.");
        return -1;
    }
    SessObject *s = (SessObject *)v;
    if (s->ctx != (PyObject *)c->ctx) {
        PyErr_SetString(PyExc_ValueError, "Session refers to a different SSLContext.");
        return -1;
    }
    if (c->server_side) {
        PyErr_SetString(PyExc_ValueError, "Cannot set session for server-side SSLSocket.");
        return -1;
    }
    if (c->hs_started) {
        PyErr_SetString(PyExc_ValueError, "Cannot set session after handshake.");
        return -1;
    }
    int ret = mbedtls_ssl_set_session(&c->ssl, &s->s);
    if (ret != 0) {
        raise_mbed(c, ret);
        return -1;
    }
    c->session_set = 1;
    c->set_id_len = s->s.id_len;
    memcpy(c->set_id, s->s.id, s->s.id_len);
    return 0;
}

static PyObject *conn_get_session_reused(ConnObject *c, void *x) {
    if (!c->handshake_done) {
        Py_RETURN_NONE;
    }
    if (!c->session_set || c->ssl.session == NULL) {
        Py_RETURN_FALSE;
    }
    const mbedtls_ssl_session *s = c->ssl.session;
    if (s->tls_version == MBEDTLS_SSL_VERSION_TLS1_2) {
        return PyBool_FromLong(s->id_len != 0 && s->id_len == c->set_id_len &&
                               memcmp(s->id, c->set_id, s->id_len) == 0);
    }
    /* TLS 1.3: resumed, so no certificate was checked: */
    return PyBool_FromLong(c->verify_mode != CERT_NONE && !c->verify_called);
}

static PyMethodDef conn_methods[] = {
    {"do_handshake", (PyCFunction)conn_do_handshake, METH_NOARGS, NULL},
    {"read", (PyCFunction)conn_read, METH_VARARGS, NULL},
    {"write", (PyCFunction)conn_write, METH_VARARGS, NULL},
    {"pending", (PyCFunction)conn_pending, METH_NOARGS, NULL},
    {"shutdown", (PyCFunction)conn_shutdown, METH_NOARGS, NULL},
    {"getpeercert", (PyCFunction)conn_getpeercert, METH_VARARGS, NULL},
    {"get_verified_chain", (PyCFunction)conn_get_verified_chain, METH_NOARGS, NULL},
    {"get_unverified_chain", (PyCFunction)conn_get_unverified_chain, METH_NOARGS, NULL},
    {"cipher", (PyCFunction)conn_cipher, METH_NOARGS, NULL},
    {"shared_ciphers", (PyCFunction)conn_shared_ciphers, METH_NOARGS, NULL},
    {"version", (PyCFunction)conn_version, METH_NOARGS, NULL},
    {"selected_alpn_protocol", (PyCFunction)conn_alpn, METH_NOARGS, NULL},
    {"compression", (PyCFunction)conn_compression, METH_NOARGS, NULL},
    {"get_channel_binding", (PyCFunction)(void (*)(void))conn_channel_binding,
     METH_VARARGS | METH_KEYWORDS, NULL},
    {"verify_client_post_handshake", (PyCFunction)conn_verify_pha, METH_NOARGS, NULL},
    {NULL, NULL, 0, NULL},
};

static PyGetSetDef conn_getset[] = {
    {"context", (getter)conn_get_context, (setter)conn_set_context, NULL, NULL},
    {"server_side", (getter)conn_get_server_side, NULL, NULL, NULL},
    {"server_hostname", (getter)conn_get_server_hostname, NULL, NULL, NULL},
    {"owner", (getter)conn_get_owner, (setter)conn_set_owner, NULL, NULL},
    {"session", (getter)conn_get_session, (setter)conn_set_session, NULL, NULL},
    {"session_reused", (getter)conn_get_session_reused, NULL, NULL, NULL},
    {NULL, NULL, NULL, NULL, NULL},
};

static PyTypeObject ConnType = {
    PyVarObject_HEAD_INIT(NULL, 0)
    .tp_name = "_ssl._SSLSocket",
    .tp_basicsize = sizeof(ConnObject),
    .tp_dealloc = (destructor)conn_dealloc,
    .tp_flags = Py_TPFLAGS_DEFAULT | Py_TPFLAGS_HAVE_GC,
    .tp_traverse = (traverseproc)conn_traverse,
    .tp_clear = (inquiry)conn_clear,
    .tp_methods = conn_methods,
    .tp_getset = conn_getset,
};

/* MODULE */

static PyObject *m_rand_bytes(PyObject *m, PyObject *args) {
    Py_ssize_t n;
    if (!PyArg_ParseTuple(args, "n:RAND_bytes", &n)) {
        return NULL;
    }
    if (n < 0) {
        PyErr_SetString(PyExc_ValueError, "num must be positive");
        return NULL;
    }
    PyObject *b = PyBytes_FromStringAndSize(NULL, n);
    if (b == NULL) {
        return NULL;
    }
    if (n > 0 && psa_generate_random((uint8_t *)PyBytes_AS_STRING(b), (size_t)n) != PSA_SUCCESS) {
        Py_DECREF(b);
        return raise_error(SSLError, E_SSL, "RAND", NULL, "random numbers failed");
    }
    return b;
}

static PyObject *m_rand_status(PyObject *m, PyObject *unused) {
    Py_RETURN_TRUE;
}

static PyObject *m_rand_add(PyObject *m, PyObject *args) {
    Py_buffer v;
    double entropy;
    if (!PyArg_ParseTuple(args, "s*d:RAND_add", &v, &entropy)) {
        return NULL;
    }
    PyBuffer_Release(&v);
    Py_RETURN_NONE;
}

static PyObject *m_default_verify_paths(PyObject *m, PyObject *unused) {
    return Py_BuildValue("(ssss)", "SSL_CERT_FILE", ZDOS_SSL_CAFILE, "SSL_CERT_DIR", ZDOS_SSL_CAPATH);
}

static PyObject *obj_tuple(size_t i) {
    return Py_BuildValue("(isss)", oids[i].nid, oids[i].sn, oids[i].ln, oids[i].oid);
}

static PyObject *m_txt2obj(PyObject *m, PyObject *args, PyObject *kw) {
    static char *kwlist[] = {"txt", "name", NULL};
    const char *txt;
    int name = 0;
    if (!PyArg_ParseTupleAndKeywords(args, kw, "s|p:txt2obj", kwlist, &txt, &name)) {
        return NULL;
    }
    for (size_t i = 0; i < sizeof(oids) / sizeof(oids[0]); i++) {
        if (strcmp(oids[i].oid, txt) == 0 ||
            (name && (strcmp(oids[i].sn, txt) == 0 || strcmp(oids[i].ln, txt) == 0))) {
            return obj_tuple(i);
        }
    }
    int dotted = txt[0] >= '0' && txt[0] <= '2' && strspn(txt, "0123456789.") == strlen(txt) &&
                 strchr(txt, '.') != NULL;
    if (dotted) {
        PyErr_SetString(PyExc_ValueError, "Unknown object");
    } else {
        PyErr_Format(PyExc_ValueError, "unknown object '%.100s'", txt);
    }
    return NULL;
}

static PyObject *m_nid2obj(PyObject *m, PyObject *args) {
    int nid;
    if (!PyArg_ParseTuple(args, "i:nid2obj", &nid)) {
        return NULL;
    }
    if (nid < 0) {
        PyErr_SetString(PyExc_ValueError, "NID must be positive.");
        return NULL;
    }
    for (size_t i = 0; i < sizeof(oids) / sizeof(oids[0]); i++) {
        if (oids[i].nid == nid) {
            return obj_tuple(i);
        }
    }
    return PyErr_Format(PyExc_ValueError, "unknown NID %i", nid);
}

static PyObject *m_test_decode_cert(PyObject *m, PyObject *path) {
    size_t len;
    unsigned char *buf = read_file(path, &len);
    if (buf == NULL) {
        return NULL;
    }
    mbedtls_x509_crt crt;
    mbedtls_x509_crt_init(&crt);
    int found = 0, err = 0;
    PyObject *r = NULL;
    if (add_pem(&crt, buf, 0, &found, &err) == 0) {
        raise_error(SSLError, E_SSL, "PEM", "NO_START_LINE", "Error decoding PEM-encoded file");
    } else {
        r = cert_dict(&crt);
    }
    mbedtls_x509_crt_free(&crt);
    PyMem_Free(buf);
    return r;
}

static PyMethodDef module_methods[] = {
    {"RAND_bytes", (PyCFunction)m_rand_bytes, METH_VARARGS, NULL},
    {"RAND_status", (PyCFunction)m_rand_status, METH_NOARGS, NULL},
    {"RAND_add", (PyCFunction)m_rand_add, METH_VARARGS, NULL},
    {"get_default_verify_paths", (PyCFunction)m_default_verify_paths, METH_NOARGS, NULL},
    {"txt2obj", (PyCFunction)(void (*)(void))m_txt2obj, METH_VARARGS | METH_KEYWORDS, NULL},
    {"nid2obj", (PyCFunction)m_nid2obj, METH_VARARGS, NULL},
    {"_test_decode_cert", (PyCFunction)m_test_decode_cert, METH_O, NULL},
    {NULL, NULL, 0, NULL},
};

static struct PyModuleDef module_def = {
    PyModuleDef_HEAD_INIT, "_ssl", NULL, -1, module_methods, NULL, NULL, NULL, NULL,
};

/* str(SSLError): its text without the number: */
static PyObject *error_str(PyObject *self) {
    PyObject *s = PyObject_GetAttrString(self, "strerror");
    if (s != NULL && PyUnicode_Check(s)) {
        return s;
    }
    Py_XDECREF(s);
    PyErr_Clear();
    PyObject *a = PyObject_GetAttrString(self, "args");
    if (a == NULL) {
        return NULL;
    }
    PyObject *r = PyObject_Str(a);
    Py_DECREF(a);
    return r;
}

static PyType_Slot error_slots[] = {
    {Py_tp_str, error_str},
    {0, NULL},
};

static PyType_Spec error_spec = {
    "ssl.SSLError", 0, 0, Py_TPFLAGS_DEFAULT | Py_TPFLAGS_BASETYPE | Py_TPFLAGS_IMMUTABLETYPE,
    error_slots,
};

static int add_exc(PyObject *m, PyObject **exc, const char *name, PyObject *base) {
    char full[64];
    snprintf(full, sizeof(full), "ssl.%s", name);
    *exc = PyErr_NewException(full, base, NULL);
    return *exc == NULL ? -1 : PyModule_AddObjectRef(m, name, *exc);
}

static const struct {
    const char *name;
    long long value;
} ints[] = {
    {"SSL_ERROR_ZERO_RETURN", E_ZERO_RETURN},
    {"SSL_ERROR_WANT_READ", E_WANT_READ},
    {"SSL_ERROR_WANT_WRITE", E_WANT_WRITE},
    {"SSL_ERROR_WANT_X509_LOOKUP", E_WANT_X509_LOOKUP},
    {"SSL_ERROR_SYSCALL", E_SYSCALL},
    {"SSL_ERROR_SSL", E_SSL},
    {"SSL_ERROR_WANT_CONNECT", E_WANT_CONNECT},
    {"SSL_ERROR_EOF", E_EOF},
    {"SSL_ERROR_INVALID_ERROR_CODE", E_INVALID},
    {"CERT_NONE", CERT_NONE},
    {"CERT_OPTIONAL", CERT_OPTIONAL},
    {"CERT_REQUIRED", CERT_REQUIRED},
    {"VERIFY_DEFAULT", 0},
    {"VERIFY_CRL_CHECK_LEAF", VF_CRL_CHECK},
    {"VERIFY_CRL_CHECK_CHAIN", VF_CRL_CHECK | VF_CRL_CHECK_ALL},
    {"VERIFY_X509_STRICT", VF_X509_STRICT},
    {"VERIFY_ALLOW_PROXY_CERTS", VF_ALLOW_PROXY_CERTS},
    {"VERIFY_X509_TRUSTED_FIRST", VF_TRUSTED_FIRST},
    {"VERIFY_X509_PARTIAL_CHAIN", VF_PARTIAL_CHAIN},
    {"ALERT_DESCRIPTION_CLOSE_NOTIFY", 0},
    {"ALERT_DESCRIPTION_UNEXPECTED_MESSAGE", 10},
    {"ALERT_DESCRIPTION_BAD_RECORD_MAC", 20},
    {"ALERT_DESCRIPTION_RECORD_OVERFLOW", 22},
    {"ALERT_DESCRIPTION_DECOMPRESSION_FAILURE", 30},
    {"ALERT_DESCRIPTION_HANDSHAKE_FAILURE", 40},
    {"ALERT_DESCRIPTION_BAD_CERTIFICATE", 42},
    {"ALERT_DESCRIPTION_UNSUPPORTED_CERTIFICATE", 43},
    {"ALERT_DESCRIPTION_CERTIFICATE_REVOKED", 44},
    {"ALERT_DESCRIPTION_CERTIFICATE_EXPIRED", 45},
    {"ALERT_DESCRIPTION_CERTIFICATE_UNKNOWN", 46},
    {"ALERT_DESCRIPTION_ILLEGAL_PARAMETER", 47},
    {"ALERT_DESCRIPTION_UNKNOWN_CA", 48},
    {"ALERT_DESCRIPTION_ACCESS_DENIED", 49},
    {"ALERT_DESCRIPTION_DECODE_ERROR", 50},
    {"ALERT_DESCRIPTION_DECRYPT_ERROR", 51},
    {"ALERT_DESCRIPTION_PROTOCOL_VERSION", 70},
    {"ALERT_DESCRIPTION_INSUFFICIENT_SECURITY", 71},
    {"ALERT_DESCRIPTION_INTERNAL_ERROR", 80},
    {"ALERT_DESCRIPTION_USER_CANCELLED", 90},
    {"ALERT_DESCRIPTION_NO_RENEGOTIATION", 100},
    {"ALERT_DESCRIPTION_UNSUPPORTED_EXTENSION", 110},
    {"ALERT_DESCRIPTION_CERTIFICATE_UNOBTAINABLE", 111},
    {"ALERT_DESCRIPTION_UNRECOGNIZED_NAME", 112},
    {"ALERT_DESCRIPTION_BAD_CERTIFICATE_STATUS_RESPONSE", 113},
    {"ALERT_DESCRIPTION_BAD_CERTIFICATE_HASH_VALUE", 114},
    {"ALERT_DESCRIPTION_UNKNOWN_PSK_IDENTITY", 115},
    {"PROTOCOL_SSLv23", P_TLS},
    {"PROTOCOL_TLS", P_TLS},
    {"PROTOCOL_TLS_CLIENT", P_TLS_CLIENT},
    {"PROTOCOL_TLS_SERVER", P_TLS_SERVER},
    {"PROTOCOL_TLSv1", P_TLS1},
    {"PROTOCOL_TLSv1_1", P_TLS1_1},
    {"PROTOCOL_TLSv1_2", P_TLS1_2},
    {"HOSTFLAG_ALWAYS_CHECK_SUBJECT", HF_ALWAYS_CHECK_SUBJECT},
    {"HOSTFLAG_NEVER_CHECK_SUBJECT", HF_NEVER_CHECK_SUBJECT},
    {"HOSTFLAG_NO_WILDCARDS", HF_NO_WILDCARDS},
    {"HOSTFLAG_NO_PARTIAL_WILDCARDS", HF_NO_PARTIAL_WILDCARDS},
    {"HOSTFLAG_MULTI_LABEL_WILDCARDS", HF_MULTI_LABEL_WILDCARDS},
    {"HOSTFLAG_SINGLE_LABEL_SUBDOMAINS", HF_SINGLE_LABEL_SUBDOMAINS},
    {"ENCODING_PEM", ENC_PEM},
    {"ENCODING_DER", ENC_DER},
    {"PROTO_MINIMUM_SUPPORTED", V_MIN},
    {"PROTO_MAXIMUM_SUPPORTED", V_MAX},
    {"PROTO_SSLv3", V_SSL3},
    {"PROTO_TLSv1", V_TLS1},
    {"PROTO_TLSv1_1", V_TLS1_1},
    {"PROTO_TLSv1_2", V_TLS1_2},
    {"PROTO_TLSv1_3", V_TLS1_3},
};

static const struct {
    const char *name;
    uint64_t value;
} options[] = {
    {"OP_ALL", OP_ALL},
    {"OP_NO_SSLv2", 0},
    {"OP_NO_SSLv3", OP_NO_SSLv3},
    {"OP_NO_TLSv1", OP_NO_TLSv1},
    {"OP_NO_TLSv1_1", OP_NO_TLSv1_1},
    {"OP_NO_TLSv1_2", OP_NO_TLSv1_2},
    {"OP_NO_TLSv1_3", OP_NO_TLSv1_3},
    {"OP_CIPHER_SERVER_PREFERENCE", OP_CIPHER_SERVER_PREFERENCE},
    {"OP_SINGLE_DH_USE", 0},
    {"OP_SINGLE_ECDH_USE", 0},
    {"OP_NO_TICKET", OP_NO_TICKET},
    {"OP_LEGACY_SERVER_CONNECT", OP_LEGACY_SERVER_CONNECT},
    {"OP_NO_COMPRESSION", OP_NO_COMPRESSION},
    {"OP_ENABLE_MIDDLEBOX_COMPAT", OP_ENABLE_MIDDLEBOX_COMPAT},
    {"OP_NO_RENEGOTIATION", OP_NO_RENEGOTIATION},
    {"OP_IGNORE_UNEXPECTED_EOF", OP_IGNORE_UNEXPECTED_EOF},
    {"OP_ENABLE_KTLS", OP_ENABLE_KTLS},
};

static const struct {
    const char *name;
    int value;
} flags[] = {
    {"HAS_SNI", 1}, {"HAS_TLS_UNIQUE", 0}, {"HAS_ECDH", 1}, {"HAS_NPN", 0},
    {"HAS_ALPN", 1}, {"HAS_SSLv2", 0}, {"HAS_SSLv3", 0}, {"HAS_TLSv1", 0},
    {"HAS_TLSv1_1", 0}, {"HAS_TLSv1_2", 1}, {"HAS_TLSv1_3", 1}, {"HAS_PSK", 0},
    {"HAS_PHA", 0},
};

PyMODINIT_FUNC PyInit__ssl(void) {
    if (psa_crypto_init() != PSA_SUCCESS) {
        PyErr_SetString(PyExc_ImportError, "_ssl: PSA crypto failed to start");
        return NULL;
    }
    if (PyType_Ready(&CtxType) < 0 || PyType_Ready(&ConnType) < 0 ||
        PyType_Ready(&BioType) < 0 || PyType_Ready(&SessType) < 0 ||
        PyType_Ready(&CertType) < 0) {
        return NULL;
    }
    PyObject *m = PyModule_Create(&module_def);
    if (m == NULL) {
        return NULL;
    }
    SSLError = PyType_FromSpecWithBases(&error_spec, PyExc_OSError);
    if (SSLError == NULL || PyModule_AddObjectRef(m, "SSLError", SSLError) < 0) {
        goto fail;
    }
    PyObject *bases = PyTuple_Pack(2, SSLError, PyExc_ValueError);
    if (bases == NULL) {
        goto fail;
    }
    int r = add_exc(m, &CertError, "SSLCertVerificationError", bases);
    Py_DECREF(bases);
    if (r < 0 || add_exc(m, &ZeroError, "SSLZeroReturnError", SSLError) < 0 ||
        add_exc(m, &WantWriteError, "SSLWantWriteError", SSLError) < 0 ||
        add_exc(m, &WantReadError, "SSLWantReadError", SSLError) < 0 ||
        add_exc(m, &SyscallError, "SSLSyscallError", SSLError) < 0 ||
        add_exc(m, &EOFError_, "SSLEOFError", SSLError) < 0) {
        goto fail;
    }
    if (PyModule_AddObjectRef(m, "_SSLContext", (PyObject *)&CtxType) < 0 ||
        PyModule_AddObjectRef(m, "_SSLSocket", (PyObject *)&ConnType) < 0 ||
        PyModule_AddObjectRef(m, "MemoryBIO", (PyObject *)&BioType) < 0 ||
        PyModule_AddObjectRef(m, "SSLSession", (PyObject *)&SessType) < 0 ||
        PyModule_AddObjectRef(m, "Certificate", (PyObject *)&CertType) < 0) {
        goto fail;
    }
    for (size_t i = 0; i < sizeof(ints) / sizeof(ints[0]); i++) {
        if (PyModule_Add(m, ints[i].name, PyLong_FromLongLong(ints[i].value)) < 0) {
            goto fail;
        }
    }
    for (size_t i = 0; i < sizeof(options) / sizeof(options[0]); i++) {
        if (PyModule_Add(m, options[i].name, PyLong_FromUnsignedLongLong(options[i].value)) < 0) {
            goto fail;
        }
    }
    for (size_t i = 0; i < sizeof(flags) / sizeof(flags[0]); i++) {
        if (PyModule_AddObjectRef(m, flags[i].name, flags[i].value ? Py_True : Py_False) < 0) {
            goto fail;
        }
    }
    /* Mbed TLS's version as OpenSSL's (major, minor, fix, patch, status): */
    unsigned long num = ((unsigned long)MBEDTLS_VERSION_MAJOR << 28) |
                        ((unsigned long)MBEDTLS_VERSION_MINOR << 20) |
                        ((unsigned long)MBEDTLS_VERSION_PATCH << 4) | 0xF;
    PyObject *info = Py_BuildValue("(iiiii)", MBEDTLS_VERSION_MAJOR, MBEDTLS_VERSION_MINOR,
                                   MBEDTLS_VERSION_PATCH, 0, 15);
    if (PyModule_Add(m, "OPENSSL_VERSION_NUMBER", PyLong_FromUnsignedLong(num)) < 0 ||
        info == NULL || PyModule_AddObjectRef(m, "OPENSSL_VERSION_INFO", info) < 0 ||
        PyModule_AddObjectRef(m, "_OPENSSL_API_VERSION", info) < 0 ||
        PyModule_AddStringConstant(m, "OPENSSL_VERSION", MBEDTLS_VERSION_STRING_FULL) < 0 ||
        PyModule_AddStringConstant(m, "_DEFAULT_CIPHERS", DEFAULT_CIPHERS) < 0) {
        Py_XDECREF(info);
        goto fail;
    }
    Py_DECREF(info);
    return m;
fail:
    Py_DECREF(m);
    return NULL;
}
