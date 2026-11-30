/* <comdef.h>: _com_error, an HRESULT and its message (FormatMessage's) */
#pragma once
#pragma GCC system_header
#include "windows.h"
#include "oleauto.h"
#ifdef __cplusplus
extern "C++" {
class _com_error {
public:
    explicit _com_error(HRESULT hr) noexcept : hr_(hr) {}
    _com_error(const _com_error &o) noexcept : hr_(o.hr_) {}
    ~_com_error() { if (msg_) LocalFree(msg_); }
    HRESULT Error() const noexcept { return hr_; }
    WORD WCode() const noexcept { return (hr_ >= (HRESULT)0x80040200 && hr_ <= (HRESULT)0x8004FFFF) ? (WORD)(hr_ - 0x80040200) : 0; }
    LPCWSTR ErrorMessage() const noexcept {
        if (!msg_) {
            DWORD n = FormatMessageW(FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS, 0, (DWORD)hr_, 0, (LPWSTR)&msg_, 0, 0);
            if (n == 0) {
                msg_ = (LPWSTR)LocalAlloc(0, 64 * sizeof(WCHAR));
                if (msg_) _snwprintf(msg_, 64, L"Unknown error 0x%08X", (unsigned)hr_);
            }
        }
        return msg_ ? msg_ : L"";
    }
private:
    HRESULT hr_;
    mutable LPWSTR msg_ = nullptr;
};
}
#endif
