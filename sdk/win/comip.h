/* <comip.h>: _com_ptr_t, a COM interface pointer that counts its
   references (Release when it goes or changes); from another
   interface through QueryInterface; CreateInstance */
#pragma once
#pragma GCC system_header
#include "windows.h"
#include "objbase.h"
#ifdef __cplusplus
#include <cstddef>
extern "C++" {

template <typename I, const IID *piid>
class _com_IIID {
public:
    typedef I Interface;
    static const IID &GetIID() noexcept { return *piid; }
};

template <typename IIID>
class _com_ptr_t {
public:
    typedef typename IIID::Interface Interface;

    _com_ptr_t() noexcept {}
    _com_ptr_t(std::nullptr_t) noexcept {}
    _com_ptr_t(Interface *q, bool addRef = true) noexcept : p_(q) { if (p_ && addRef) p_->AddRef(); }
    _com_ptr_t(const _com_ptr_t &o) noexcept : p_(o.p_) { if (p_) p_->AddRef(); }
    _com_ptr_t(_com_ptr_t &&o) noexcept : p_(o.p_) { o.p_ = nullptr; }
    // another interface: this one through its QueryInterface
    template <typename Other>
    _com_ptr_t(const Other &o) { Take(o); }
    ~_com_ptr_t() { Release(); }

    _com_ptr_t &operator=(const _com_ptr_t &o) noexcept {
        if (o.p_) o.p_->AddRef();
        Release();
        p_ = o.p_;
        return *this;
    }
    _com_ptr_t &operator=(_com_ptr_t &&o) noexcept {
        if (this != &o) {
            Release();
            p_ = o.p_;
            o.p_ = nullptr;
        }
        return *this;
    }
    _com_ptr_t &operator=(Interface *q) noexcept {
        if (q) q->AddRef();
        Release();
        p_ = q;
        return *this;
    }
    _com_ptr_t &operator=(std::nullptr_t) noexcept {
        Release();
        return *this;
    }
    template <typename Other>
    _com_ptr_t &operator=(const Other &o) {
        Release();
        Take(o);
        return *this;
    }

    void Attach(Interface *q) noexcept {
        Release();
        p_ = q;
    }
    void Attach(Interface *q, bool addRef) noexcept {
        if (q && addRef) q->AddRef();
        Attach(q);
    }
    Interface *Detach() noexcept {
        Interface *q = p_;
        p_ = nullptr;
        return q;
    }
    void Release() noexcept {
        if (p_) {
            Interface *q = p_;
            p_ = nullptr;
            q->Release();
        }
    }
    void AddRef() noexcept { if (p_) p_->AddRef(); }
    Interface *GetInterfacePtr() const noexcept { return p_; }
    Interface *&GetInterfacePtr() noexcept { return p_; }

    HRESULT CreateInstance(const CLSID &clsid, IUnknown *outer = nullptr, DWORD ctx = CLSCTX_ALL) noexcept {
        Release();
        return CoCreateInstance(clsid, outer, ctx, IIID::GetIID(), reinterpret_cast<void **>(&p_));
    }
    template <typename Q>
    HRESULT QueryInterface(const IID &iid, Q *&out) const noexcept {
        return p_ ? p_->QueryInterface(iid, reinterpret_cast<void **>(&out)) : E_POINTER;
    }

    operator Interface *() const noexcept { return p_; }
    Interface *operator->() const noexcept { return p_; }
    Interface &operator*() const noexcept { return *p_; }
    // for an out parameter: the one held released first
    Interface **operator&() noexcept {
        Release();
        return &p_;
    }
    explicit operator bool() const noexcept { return p_ != nullptr; }
    bool operator!() const noexcept { return p_ == nullptr; }
    bool operator==(const Interface *q) const noexcept { return p_ == q; }
    bool operator!=(const Interface *q) const noexcept { return p_ != q; }
    bool operator==(std::nullptr_t) const noexcept { return p_ == nullptr; }
    bool operator!=(std::nullptr_t) const noexcept { return p_ != nullptr; }

private:
    // through the object's own QueryInterface (an object of several
    // interfaces has several IUnknowns)
    template <typename T>
    void Take(T *q) {
        if (q) q->QueryInterface(IIID::GetIID(), reinterpret_cast<void **>(&p_));
    }
    template <typename OIIID>
    void Take(const _com_ptr_t<OIIID> &q) { Take(q.GetInterfacePtr()); }

    Interface *p_ = nullptr;
};
}
#endif
