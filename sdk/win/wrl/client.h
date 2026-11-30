/* <wrl/client.h>: Microsoft::WRL::ComPtr, a COM interface pointer that
   releases what it holds (C++). Not As<T>() (it needs __uuidof):
   QueryInterface with the IID. */
#pragma once
#pragma GCC system_header
#include "../objbase.h"
#ifdef __cplusplus
namespace Microsoft {
namespace WRL {

template <typename T> class ComPtr {
public:
    typedef T InterfaceType;
    ComPtr() noexcept : p(nullptr) {}
    ComPtr(decltype(nullptr)) noexcept : p(nullptr) {}
    template <typename U> ComPtr(U *q) noexcept : p(q) { if (p) p->AddRef(); }
    ComPtr(const ComPtr &o) noexcept : p(o.p) { if (p) p->AddRef(); }
    template <typename U> ComPtr(const ComPtr<U> &o) noexcept : p(o.Get()) { if (p) p->AddRef(); }
    ComPtr(ComPtr &&o) noexcept : p(o.p) { o.p = nullptr; }
    ~ComPtr() { Reset(); }
    ComPtr &operator=(decltype(nullptr)) noexcept { Reset(); return *this; }
    ComPtr &operator=(T *q) noexcept { if (q) q->AddRef(); Reset(); p = q; return *this; }
    ComPtr &operator=(const ComPtr &o) noexcept { return *this = o.p; }
    ComPtr &operator=(ComPtr &&o) noexcept { if (this != &o) { Reset(); p = o.p; o.p = nullptr; } return *this; }
    T *Get() const noexcept { return p; }
    T *operator->() const noexcept { return p; }
    explicit operator bool() const noexcept { return p != nullptr; }
    T *const *GetAddressOf() const noexcept { return &p; }
    T **GetAddressOf() noexcept { return &p; }
    T **ReleaseAndGetAddressOf() noexcept { Reset(); return &p; }
    T **operator&() noexcept { return ReleaseAndGetAddressOf(); }
    unsigned long Reset() noexcept {
        unsigned long n = 0;
        if (p) { T *q = p; p = nullptr; n = q->Release(); }
        return n;
    }
    void Attach(T *q) noexcept { Reset(); p = q; }
    T *Detach() noexcept { T *q = p; p = nullptr; return q; }
    void Swap(ComPtr &o) noexcept { T *q = p; p = o.p; o.p = q; }
    HRESULT CopyTo(T **out) const noexcept { if (p) p->AddRef(); *out = p; return S_OK; }
    HRESULT CopyTo(REFIID iid, void **out) const noexcept { return p ? p->QueryInterface(iid, out) : E_POINTER; }

private:
    T *p;
};

template <typename T, typename U> bool operator==(const ComPtr<T> &a, const ComPtr<U> &b) noexcept { return a.Get() == b.Get(); }
template <typename T, typename U> bool operator!=(const ComPtr<T> &a, const ComPtr<U> &b) noexcept { return a.Get() != b.Get(); }
template <typename T> bool operator==(const ComPtr<T> &a, decltype(nullptr)) noexcept { return !a; }
template <typename T> bool operator!=(const ComPtr<T> &a, decltype(nullptr)) noexcept { return !!a; }

} // namespace WRL
} // namespace Microsoft
#endif
