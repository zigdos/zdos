/* <dsound.h>: DirectSound (DSOUND.ZDL; link -ldsound): sound buffers
   mixed in software, the primary buffer, 3D sound, position
   notifications; no capture device, no effects (DMOs). The GUIDs
   are here, not in a dxguid library. */
#pragma once
#pragma GCC system_header
#include "windows.h"
#include "mmsystem.h"
#include "objbase.h"
#include <float.h>
#ifdef __cplusplus
extern "C" {
#endif

#ifndef DIRECTSOUND_VERSION
#define DIRECTSOUND_VERSION 0x0900
#endif

/* SHARED WITH DIRECT3D */
#ifndef DX_SHARED_DEFINES
#define DX_SHARED_DEFINES
typedef float D3DVALUE, *LPD3DVALUE;
#ifndef D3DCOLOR_DEFINED
typedef DWORD D3DCOLOR;
#define D3DCOLOR_DEFINED
#endif
#ifndef D3DVECTOR_DEFINED
typedef struct _D3DVECTOR { float x, y, z; } D3DVECTOR;
#define D3DVECTOR_DEFINED
#endif
typedef D3DVECTOR *LPD3DVECTOR;
#endif

/* GUIDS */
#define ZDOS_DS_GUID(n, l, w1, w2, b1, b2, b3, b4, b5, b6, b7, b8) \
    static const GUID n __attribute__((unused)) = {l, w1, w2, {b1, b2, b3, b4, b5, b6, b7, b8}}
ZDOS_DS_GUID(CLSID_DirectSound, 0x47D4D946, 0x62E8, 0x11CF, 0x93, 0xBC, 0x44, 0x45, 0x53, 0x54, 0x00, 0x00);
ZDOS_DS_GUID(CLSID_DirectSound8, 0x3901CC3F, 0x84B5, 0x4FA4, 0xBA, 0x35, 0xAA, 0x81, 0x72, 0xB8, 0xA0, 0x9B);
ZDOS_DS_GUID(CLSID_DirectSoundCapture, 0xB0210780, 0x89CD, 0x11D0, 0xAF, 0x08, 0x00, 0xA0, 0xC9, 0x25, 0xCD, 0x16);
ZDOS_DS_GUID(CLSID_DirectSoundCapture8, 0xE4BCAC13, 0x7F99, 0x4908, 0x9A, 0x8E, 0x74, 0xE3, 0xBF, 0x24, 0xB6, 0xE1);
ZDOS_DS_GUID(CLSID_DirectSoundFullDuplex, 0xFEA4300C, 0x7959, 0x4147, 0xB2, 0x6A, 0x23, 0x77, 0xB9, 0xE7, 0xA9, 0x1D);
ZDOS_DS_GUID(DSDEVID_DefaultPlayback, 0xDEF00000, 0x9C6D, 0x47ED, 0xAA, 0xF1, 0x4D, 0xDA, 0x8F, 0x2B, 0x5C, 0x03);
ZDOS_DS_GUID(DSDEVID_DefaultCapture, 0xDEF00001, 0x9C6D, 0x47ED, 0xAA, 0xF1, 0x4D, 0xDA, 0x8F, 0x2B, 0x5C, 0x03);
ZDOS_DS_GUID(DSDEVID_DefaultVoicePlayback, 0xDEF00002, 0x9C6D, 0x47ED, 0xAA, 0xF1, 0x4D, 0xDA, 0x8F, 0x2B, 0x5C, 0x03);
ZDOS_DS_GUID(DSDEVID_DefaultVoiceCapture, 0xDEF00003, 0x9C6D, 0x47ED, 0xAA, 0xF1, 0x4D, 0xDA, 0x8F, 0x2B, 0x5C, 0x03);
ZDOS_DS_GUID(IID_IDirectSound, 0x279AFA83, 0x4981, 0x11CE, 0xA5, 0x21, 0x00, 0x20, 0xAF, 0x0B, 0xE5, 0x60);
ZDOS_DS_GUID(IID_IDirectSound8, 0xC50A7E93, 0xF395, 0x4834, 0x9E, 0xF6, 0x7F, 0xA9, 0x9D, 0xE5, 0x09, 0x66);
ZDOS_DS_GUID(IID_IDirectSoundBuffer, 0x279AFA85, 0x4981, 0x11CE, 0xA5, 0x21, 0x00, 0x20, 0xAF, 0x0B, 0xE5, 0x60);
ZDOS_DS_GUID(IID_IDirectSoundBuffer8, 0x6825A449, 0x7524, 0x4D82, 0x92, 0x0F, 0x50, 0xE3, 0x6A, 0xB3, 0xAB, 0x1E);
ZDOS_DS_GUID(IID_IDirectSound3DListener, 0x279AFA84, 0x4981, 0x11CE, 0xA5, 0x21, 0x00, 0x20, 0xAF, 0x0B, 0xE5, 0x60);
ZDOS_DS_GUID(IID_IDirectSound3DBuffer, 0x279AFA86, 0x4981, 0x11CE, 0xA5, 0x21, 0x00, 0x20, 0xAF, 0x0B, 0xE5, 0x60);
ZDOS_DS_GUID(IID_IDirectSoundCapture, 0xB0210781, 0x89CD, 0x11D0, 0xAF, 0x08, 0x00, 0xA0, 0xC9, 0x25, 0xCD, 0x16);
ZDOS_DS_GUID(IID_IDirectSoundCaptureBuffer, 0xB0210782, 0x89CD, 0x11D0, 0xAF, 0x08, 0x00, 0xA0, 0xC9, 0x25, 0xCD, 0x16);
ZDOS_DS_GUID(IID_IDirectSoundCaptureBuffer8, 0x00990DF4, 0x0DBB, 0x4872, 0x83, 0x3E, 0x6D, 0x30, 0x3E, 0x80, 0xAE, 0xB6);
ZDOS_DS_GUID(IID_IDirectSoundNotify, 0xB0210783, 0x89CD, 0x11D0, 0xAF, 0x08, 0x00, 0xA0, 0xC9, 0x25, 0xCD, 0x16);
ZDOS_DS_GUID(IID_IDirectSoundFullDuplex, 0xEDCB4C7A, 0xDAAB, 0x4216, 0xA4, 0x2E, 0x6C, 0x50, 0x59, 0x6D, 0xDC, 0x1D);
ZDOS_DS_GUID(IID_IKsPropertySet, 0x31EFAC30, 0x515C, 0x11D0, 0xA9, 0xAA, 0x00, 0xAA, 0x00, 0x61, 0xBE, 0x93);
#define DS3DALG_DEFAULT GUID_NULL
ZDOS_DS_GUID(DS3DALG_NO_VIRTUALIZATION, 0xC241333F, 0x1C1B, 0x11D2, 0x94, 0xF5, 0x00, 0xC0, 0x4F, 0xC2, 0x8A, 0xCA);
ZDOS_DS_GUID(DS3DALG_HRTF_FULL, 0xC2413340, 0x1C1B, 0x11D2, 0x94, 0xF5, 0x00, 0xC0, 0x4F, 0xC2, 0x8A, 0xCA);
ZDOS_DS_GUID(DS3DALG_HRTF_LIGHT, 0xC2413342, 0x1C1B, 0x11D2, 0x94, 0xF5, 0x00, 0xC0, 0x4F, 0xC2, 0x8A, 0xCA);
ZDOS_DS_GUID(GUID_DSFX_STANDARD_GARGLE, 0xDAFD8210, 0x5711, 0x4B91, 0x9F, 0xE3, 0xF7, 0x5B, 0x7A, 0xE2, 0x79, 0xBF);
ZDOS_DS_GUID(GUID_DSFX_STANDARD_CHORUS, 0xEFE6629C, 0x81F7, 0x4281, 0xBD, 0x91, 0xC9, 0xD6, 0x04, 0xA9, 0x5A, 0xF6);
ZDOS_DS_GUID(GUID_DSFX_STANDARD_FLANGER, 0xEFCA3D92, 0xDFD8, 0x4672, 0xA6, 0x03, 0x74, 0x20, 0x89, 0x4B, 0xAD, 0x98);
ZDOS_DS_GUID(GUID_DSFX_STANDARD_ECHO, 0xEF3E932C, 0xD40B, 0x4F51, 0x8C, 0xCF, 0x3F, 0x98, 0xF1, 0xB2, 0x9D, 0x5D);
ZDOS_DS_GUID(GUID_DSFX_STANDARD_DISTORTION, 0xEF114C90, 0xCD1D, 0x484E, 0x96, 0xE5, 0x09, 0xCF, 0xAF, 0x91, 0x2A, 0x21);
ZDOS_DS_GUID(GUID_DSFX_STANDARD_COMPRESSOR, 0xEF011F79, 0x4000, 0x406D, 0x87, 0xAF, 0xBF, 0xFB, 0x3F, 0xC3, 0x9D, 0x57);
ZDOS_DS_GUID(GUID_DSFX_STANDARD_PARAMEQ, 0x120CED89, 0x3BF4, 0x4173, 0xA1, 0x32, 0x3C, 0xB4, 0x06, 0xCF, 0x32, 0x31);
ZDOS_DS_GUID(GUID_DSFX_STANDARD_I3DL2REVERB, 0xEF985E71, 0xD5C7, 0x42D4, 0xBA, 0x4D, 0x2D, 0x07, 0x3E, 0x2E, 0x96, 0xF4);
ZDOS_DS_GUID(GUID_DSFX_WAVES_REVERB, 0x87FC0268, 0x9A55, 0x4360, 0x95, 0xAA, 0x00, 0x4A, 0x1D, 0x9D, 0xE2, 0x6C);

/* RESULTS */
#define DS_OK S_OK
#define DS_NO_VIRTUALIZATION ((HRESULT)0x0878000AL)
#define DS_INCOMPLETE ((HRESULT)0x08780014L)
#define DSERR_ALLOCATED ((HRESULT)0x8878000AL)
#define DSERR_CONTROLUNAVAIL ((HRESULT)0x8878001EL)
#define DSERR_INVALIDPARAM E_INVALIDARG
#define DSERR_INVALIDCALL ((HRESULT)0x88780032L)
#define DSERR_GENERIC E_FAIL
#define DSERR_PRIOLEVELNEEDED ((HRESULT)0x88780046L)
#define DSERR_OUTOFMEMORY E_OUTOFMEMORY
#define DSERR_BADFORMAT ((HRESULT)0x88780064L)
#define DSERR_UNSUPPORTED E_NOTIMPL
#define DSERR_NODRIVER ((HRESULT)0x88780078L)
#define DSERR_ALREADYINITIALIZED ((HRESULT)0x88780082L)
#define DSERR_NOAGGREGATION CLASS_E_NOAGGREGATION
#define DSERR_BUFFERLOST ((HRESULT)0x88780096L)
#define DSERR_OTHERAPPHASPRIO ((HRESULT)0x887800A0L)
#define DSERR_UNINITIALIZED ((HRESULT)0x887800AAL)
#define DSERR_NOINTERFACE E_NOINTERFACE
#define DSERR_ACCESSDENIED E_ACCESSDENIED
#define DSERR_BUFFERTOOSMALL ((HRESULT)0x887800B4L)
#define DSERR_DS8_REQUIRED ((HRESULT)0x887800BEL)
#define DSERR_SENDLOOP ((HRESULT)0x887800C8L)
#define DSERR_BADSENDBUFFERGUID ((HRESULT)0x887800D2L)
#define DSERR_FXUNAVAILABLE ((HRESULT)0x887800DCL)
#define DSERR_OBJECTNOTFOUND ((HRESULT)0x88781161L)
#ifndef CLASS_E_NOAGGREGATION
#define CLASS_E_NOAGGREGATION ((HRESULT)0x80040110L)
#endif

/* FLAGS AND LIMITS */
#define DSCAPS_PRIMARYMONO 0x00000001
#define DSCAPS_PRIMARYSTEREO 0x00000002
#define DSCAPS_PRIMARY8BIT 0x00000004
#define DSCAPS_PRIMARY16BIT 0x00000008
#define DSCAPS_CONTINUOUSRATE 0x00000010
#define DSCAPS_EMULDRIVER 0x00000020
#define DSCAPS_CERTIFIED 0x00000040
#define DSCAPS_SECONDARYMONO 0x00000100
#define DSCAPS_SECONDARYSTEREO 0x00000200
#define DSCAPS_SECONDARY8BIT 0x00000400
#define DSCAPS_SECONDARY16BIT 0x00000800

#define DSSCL_NORMAL 1
#define DSSCL_PRIORITY 2
#define DSSCL_EXCLUSIVE 3
#define DSSCL_WRITEPRIMARY 4

#define DSSPEAKER_DIRECTOUT 0
#define DSSPEAKER_HEADPHONE 1
#define DSSPEAKER_MONO 2
#define DSSPEAKER_QUAD 3
#define DSSPEAKER_STEREO 4
#define DSSPEAKER_SURROUND 5
#define DSSPEAKER_5POINT1 6
#define DSSPEAKER_7POINT1 7
#define DSSPEAKER_7POINT1_SURROUND 8
#define DSSPEAKER_5POINT1_SURROUND 9
#define DSSPEAKER_7POINT1_WIDE DSSPEAKER_7POINT1
#define DSSPEAKER_5POINT1_BACK DSSPEAKER_5POINT1
#define DSSPEAKER_GEOMETRY_MIN 5
#define DSSPEAKER_GEOMETRY_NARROW 10
#define DSSPEAKER_GEOMETRY_WIDE 20
#define DSSPEAKER_GEOMETRY_MAX 180
#define DSSPEAKER_COMBINED(c, g) ((DWORD)(((BYTE)(c)) | ((DWORD)((BYTE)(g))) << 16))
#define DSSPEAKER_CONFIG(a) ((BYTE)(a))
#define DSSPEAKER_GEOMETRY(a) ((BYTE)(((DWORD)(a) >> 16) & 0x00FF))

#define DSBCAPS_PRIMARYBUFFER 0x00000001
#define DSBCAPS_STATIC 0x00000002
#define DSBCAPS_LOCHARDWARE 0x00000004
#define DSBCAPS_LOCSOFTWARE 0x00000008
#define DSBCAPS_CTRL3D 0x00000010
#define DSBCAPS_CTRLFREQUENCY 0x00000020
#define DSBCAPS_CTRLPAN 0x00000040
#define DSBCAPS_CTRLVOLUME 0x00000080
#define DSBCAPS_CTRLPOSITIONNOTIFY 0x00000100
#define DSBCAPS_CTRLFX 0x00000200
#define DSBCAPS_STICKYFOCUS 0x00004000
#define DSBCAPS_GLOBALFOCUS 0x00008000
#define DSBCAPS_GETCURRENTPOSITION2 0x00010000
#define DSBCAPS_MUTE3DATMAXDISTANCE 0x00020000
#define DSBCAPS_LOCDEFER 0x00040000
#define DSBCAPS_TRUEPLAYPOSITION 0x00080000
#define DSBCAPS_CTRLDEFAULT (DSBCAPS_CTRLFREQUENCY | DSBCAPS_CTRLPAN | DSBCAPS_CTRLVOLUME)
#define DSBCAPS_CTRLALL (DSBCAPS_CTRLDEFAULT | DSBCAPS_CTRL3D | DSBCAPS_CTRLPOSITIONNOTIFY)

#define DSBPLAY_LOOPING 0x00000001
#define DSBPLAY_LOCHARDWARE 0x00000002
#define DSBPLAY_LOCSOFTWARE 0x00000004
#define DSBPLAY_TERMINATEBY_TIME 0x00000008
#define DSBPLAY_TERMINATEBY_DISTANCE 0x00000010
#define DSBPLAY_TERMINATEBY_PRIORITY 0x00000020

#define DSBSTATUS_PLAYING 0x00000001
#define DSBSTATUS_BUFFERLOST 0x00000002
#define DSBSTATUS_LOOPING 0x00000004
#define DSBSTATUS_LOCHARDWARE 0x00000008
#define DSBSTATUS_LOCSOFTWARE 0x00000010
#define DSBSTATUS_TERMINATED 0x00000020

#define DSBLOCK_FROMWRITECURSOR 0x00000001
#define DSBLOCK_ENTIREBUFFER 0x00000002

#define DSBFREQUENCY_ORIGINAL 0
#define DSBFREQUENCY_MIN 100
#define DSBFREQUENCY_MAX 200000
#define DSBPAN_LEFT -10000
#define DSBPAN_CENTER 0
#define DSBPAN_RIGHT 10000
#define DSBVOLUME_MIN -10000
#define DSBVOLUME_MAX 0
#define DSBSIZE_MIN 4
#define DSBSIZE_MAX 0x0FFFFFFF
#define DSBSIZE_FX_MIN 150
#define DSBPN_OFFSETSTOP 0xFFFFFFFF
#define DS_CERTIFIED 0x00000000
#define DS_UNCERTIFIED 0x00000001

#define DS3D_IMMEDIATE 0x00000000
#define DS3D_DEFERRED 0x00000001
#define DS3D_MINDISTANCEFACTOR FLT_MIN
#define DS3D_MAXDISTANCEFACTOR FLT_MAX
#define DS3D_DEFAULTDISTANCEFACTOR 1.0f
#define DS3D_MINROLLOFFFACTOR 0.0f
#define DS3D_MAXROLLOFFFACTOR 10.0f
#define DS3D_DEFAULTROLLOFFFACTOR 1.0f
#define DS3D_MINDOPPLERFACTOR 0.0f
#define DS3D_MAXDOPPLERFACTOR 10.0f
#define DS3D_DEFAULTDOPPLERFACTOR 1.0f
#define DS3D_DEFAULTMINDISTANCE 1.0f
#define DS3D_DEFAULTMAXDISTANCE 1000000000.0f
#define DS3D_MINCONEANGLE 0
#define DS3D_MAXCONEANGLE 360
#define DS3D_DEFAULTCONEANGLE 360
#define DS3D_DEFAULTCONEOUTSIDEVOLUME DSBVOLUME_MAX
#define DS3DMODE_NORMAL 0x00000000
#define DS3DMODE_HEADRELATIVE 0x00000001
#define DS3DMODE_DISABLE 0x00000002

#define DSFX_LOCHARDWARE 0x00000001
#define DSFX_LOCSOFTWARE 0x00000002
#define DSFXR_PRESENT 0
#define DSFXR_LOCHARDWARE 1
#define DSFXR_LOCSOFTWARE 2
#define DSFXR_UNALLOCATED 3
#define DSFXR_FAILED 4
#define DSFXR_UNKNOWN 5
#define DSFXR_SENDLOOP 6

#define DSCBCAPS_CTRLFX 0x00000200
#define DSCBCAPS_WAVEMAPPED 0x80000000
#define DSCBLOCK_ENTIREBUFFER 0x00000001
#define DSCBSTATUS_CAPTURING 0x00000001
#define DSCBSTATUS_LOOPING 0x00000002
#define DSCBSTART_LOOPING 0x00000001

#define KSPROPERTY_SUPPORT_GET 0x00000001
#define KSPROPERTY_SUPPORT_SET 0x00000002

/* STRUCTURES */
typedef struct _DSCAPS {
    DWORD dwSize, dwFlags, dwMinSecondarySampleRate, dwMaxSecondarySampleRate, dwPrimaryBuffers;
    DWORD dwMaxHwMixingAllBuffers, dwMaxHwMixingStaticBuffers, dwMaxHwMixingStreamingBuffers;
    DWORD dwFreeHwMixingAllBuffers, dwFreeHwMixingStaticBuffers, dwFreeHwMixingStreamingBuffers;
    DWORD dwMaxHw3DAllBuffers, dwMaxHw3DStaticBuffers, dwMaxHw3DStreamingBuffers;
    DWORD dwFreeHw3DAllBuffers, dwFreeHw3DStaticBuffers, dwFreeHw3DStreamingBuffers;
    DWORD dwTotalHwMemBytes, dwFreeHwMemBytes, dwMaxContigFreeHwMemBytes;
    DWORD dwUnlockTransferRateHwBuffers, dwPlayCpuOverheadSwBuffers, dwReserved1, dwReserved2;
} DSCAPS, *LPDSCAPS;
typedef const DSCAPS *LPCDSCAPS;

typedef struct _DSBCAPS { DWORD dwSize, dwFlags, dwBufferBytes, dwUnlockTransferRate, dwPlayCpuOverhead; } DSBCAPS, *LPDSBCAPS;
typedef const DSBCAPS *LPCDSBCAPS;

typedef struct _DSEFFECTDESC { DWORD dwSize, dwFlags; GUID guidDSFXClass; DWORD_PTR dwReserved1, dwReserved2; } DSEFFECTDESC, *LPDSEFFECTDESC;
typedef const DSEFFECTDESC *LPCDSEFFECTDESC;

typedef struct _DSBUFFERDESC {
    DWORD dwSize, dwFlags, dwBufferBytes, dwReserved;
    LPWAVEFORMATEX lpwfxFormat;
    GUID guid3DAlgorithm;
} DSBUFFERDESC, *LPDSBUFFERDESC;
typedef const DSBUFFERDESC *LPCDSBUFFERDESC;
/* DirectX 7's: no 3D algorithm */
typedef struct _DSBUFFERDESC1 {
    DWORD dwSize, dwFlags, dwBufferBytes, dwReserved;
    LPWAVEFORMATEX lpwfxFormat;
} DSBUFFERDESC1, *LPDSBUFFERDESC1;
typedef const DSBUFFERDESC1 *LPCDSBUFFERDESC1;

typedef struct _DS3DBUFFER {
    DWORD dwSize;
    D3DVECTOR vPosition, vVelocity;
    DWORD dwInsideConeAngle, dwOutsideConeAngle;
    D3DVECTOR vConeOrientation;
    LONG lConeOutsideVolume;
    D3DVALUE flMinDistance, flMaxDistance;
    DWORD dwMode;
} DS3DBUFFER, *LPDS3DBUFFER;
typedef const DS3DBUFFER *LPCDS3DBUFFER;

typedef struct _DS3DLISTENER {
    DWORD dwSize;
    D3DVECTOR vPosition, vVelocity;
    D3DVALUE flDistanceFactor, flRolloffFactor, flDopplerFactor;
    D3DVECTOR vOrientFront, vOrientTop;
} DS3DLISTENER, *LPDS3DLISTENER;
typedef const DS3DLISTENER *LPCDS3DLISTENER;

typedef struct _DSBPOSITIONNOTIFY { DWORD dwOffset; HANDLE hEventNotify; } DSBPOSITIONNOTIFY, *LPDSBPOSITIONNOTIFY;
typedef const DSBPOSITIONNOTIFY *LPCDSBPOSITIONNOTIFY;

typedef struct _DSCCAPS { DWORD dwSize, dwFlags, dwFormats, dwChannels; } DSCCAPS, *LPDSCCAPS;
typedef const DSCCAPS *LPCDSCCAPS;
typedef struct _DSCEFFECTDESC { DWORD dwSize, dwFlags; GUID guidDSCFXClass, guidDSCFXInstance; DWORD dwReserved1, dwReserved2; } DSCEFFECTDESC, *LPDSCEFFECTDESC;
typedef const DSCEFFECTDESC *LPCDSCEFFECTDESC;
typedef struct _DSCBUFFERDESC {
    DWORD dwSize, dwFlags, dwBufferBytes, dwReserved;
    LPWAVEFORMATEX lpwfxFormat;
    DWORD dwFXCount;
    LPDSCEFFECTDESC lpDSCFXDesc;
} DSCBUFFERDESC, *LPDSCBUFFERDESC;
typedef const DSCBUFFERDESC *LPCDSCBUFFERDESC;
typedef struct _DSCBCAPS { DWORD dwSize, dwFlags, dwBufferBytes, dwReserved; } DSCBCAPS, *LPDSCBCAPS;
typedef const DSCBCAPS *LPCDSCBCAPS;

typedef BOOL(CALLBACK *LPDSENUMCALLBACKA)(LPGUID, LPCSTR, LPCSTR, LPVOID);
typedef BOOL(CALLBACK *LPDSENUMCALLBACKW)(LPGUID, LPCWSTR, LPCWSTR, LPVOID);

/* INTERFACES */
typedef struct IDirectSound IDirectSound, *LPDIRECTSOUND;
typedef struct IDirectSound8 IDirectSound8, *LPDIRECTSOUND8;
typedef struct IDirectSoundBuffer IDirectSoundBuffer, *LPDIRECTSOUNDBUFFER;
typedef struct IDirectSoundBuffer8 IDirectSoundBuffer8, *LPDIRECTSOUNDBUFFER8;
typedef struct IDirectSound3DListener IDirectSound3DListener, *LPDIRECTSOUND3DLISTENER;
typedef struct IDirectSound3DBuffer IDirectSound3DBuffer, *LPDIRECTSOUND3DBUFFER;
typedef struct IDirectSoundNotify IDirectSoundNotify, *LPDIRECTSOUNDNOTIFY;
typedef struct IKsPropertySet IKsPropertySet, *LPKSPROPERTYSET;
typedef struct IDirectSoundCapture IDirectSoundCapture, *LPDIRECTSOUNDCAPTURE;
typedef struct IDirectSoundCaptureBuffer IDirectSoundCaptureBuffer, *LPDIRECTSOUNDCAPTUREBUFFER;
typedef struct IDirectSoundFullDuplex IDirectSoundFullDuplex, *LPDIRECTSOUNDFULLDUPLEX;
#define IDirectSoundCapture8 IDirectSoundCapture
#define IDirectSoundCaptureBuffer8 IDirectSoundCaptureBuffer
#define IDirectSoundNotify8 IDirectSoundNotify
#define IDirectSound3DListener8 IDirectSound3DListener
#define IDirectSound3DBuffer8 IDirectSound3DBuffer
typedef LPDIRECTSOUNDCAPTURE LPDIRECTSOUNDCAPTURE8;
typedef LPDIRECTSOUNDCAPTUREBUFFER LPDIRECTSOUNDCAPTUREBUFFER8;
typedef LPDIRECTSOUNDNOTIFY LPDIRECTSOUNDNOTIFY8;
typedef LPDIRECTSOUND3DLISTENER LPDIRECTSOUND3DLISTENER8;
typedef LPDIRECTSOUND3DBUFFER LPDIRECTSOUND3DBUFFER8;
typedef LPDIRECTSOUNDFULLDUPLEX LPDIRECTSOUNDFULLDUPLEX8;

#undef INTERFACE
#define INTERFACE IDirectSound
DECLARE_INTERFACE_(IDirectSound, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID, LPVOID *) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(CreateSoundBuffer)(THIS_ LPCDSBUFFERDESC, LPDIRECTSOUNDBUFFER *, LPUNKNOWN) PURE;
    STDMETHOD(GetCaps)(THIS_ LPDSCAPS) PURE;
    STDMETHOD(DuplicateSoundBuffer)(THIS_ LPDIRECTSOUNDBUFFER, LPDIRECTSOUNDBUFFER *) PURE;
    STDMETHOD(SetCooperativeLevel)(THIS_ HWND, DWORD) PURE;
    STDMETHOD(Compact)(THIS) PURE;
    STDMETHOD(GetSpeakerConfig)(THIS_ LPDWORD) PURE;
    STDMETHOD(SetSpeakerConfig)(THIS_ DWORD) PURE;
    STDMETHOD(Initialize)(THIS_ LPCGUID) PURE;
};
#undef INTERFACE

#define INTERFACE IDirectSound8
DECLARE_INTERFACE_(IDirectSound8, IDirectSound) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID, LPVOID *) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    STDMETHOD(CreateSoundBuffer)(THIS_ LPCDSBUFFERDESC, LPDIRECTSOUNDBUFFER *, LPUNKNOWN) PURE;
    STDMETHOD(GetCaps)(THIS_ LPDSCAPS) PURE;
    STDMETHOD(DuplicateSoundBuffer)(THIS_ LPDIRECTSOUNDBUFFER, LPDIRECTSOUNDBUFFER *) PURE;
    STDMETHOD(SetCooperativeLevel)(THIS_ HWND, DWORD) PURE;
    STDMETHOD(Compact)(THIS) PURE;
    STDMETHOD(GetSpeakerConfig)(THIS_ LPDWORD) PURE;
    STDMETHOD(SetSpeakerConfig)(THIS_ DWORD) PURE;
    STDMETHOD(Initialize)(THIS_ LPCGUID) PURE;
#endif
    STDMETHOD(VerifyCertification)(THIS_ LPDWORD) PURE;
};
#undef INTERFACE

#define ZDOS_DSBUFFER_METHODS \
    STDMETHOD(GetCaps)(THIS_ LPDSBCAPS) PURE; \
    STDMETHOD(GetCurrentPosition)(THIS_ LPDWORD, LPDWORD) PURE; \
    STDMETHOD(GetFormat)(THIS_ LPWAVEFORMATEX, DWORD, LPDWORD) PURE; \
    STDMETHOD(GetVolume)(THIS_ LPLONG) PURE; \
    STDMETHOD(GetPan)(THIS_ LPLONG) PURE; \
    STDMETHOD(GetFrequency)(THIS_ LPDWORD) PURE; \
    STDMETHOD(GetStatus)(THIS_ LPDWORD) PURE; \
    STDMETHOD(Initialize)(THIS_ LPDIRECTSOUND, LPCDSBUFFERDESC) PURE; \
    STDMETHOD(Lock)(THIS_ DWORD, DWORD, LPVOID *, LPDWORD, LPVOID *, LPDWORD, DWORD) PURE; \
    STDMETHOD(Play)(THIS_ DWORD, DWORD, DWORD) PURE; \
    STDMETHOD(SetCurrentPosition)(THIS_ DWORD) PURE; \
    STDMETHOD(SetFormat)(THIS_ LPCWAVEFORMATEX) PURE; \
    STDMETHOD(SetVolume)(THIS_ LONG) PURE; \
    STDMETHOD(SetPan)(THIS_ LONG) PURE; \
    STDMETHOD(SetFrequency)(THIS_ DWORD) PURE; \
    STDMETHOD(Stop)(THIS) PURE; \
    STDMETHOD(Unlock)(THIS_ LPVOID, DWORD, LPVOID, DWORD) PURE; \
    STDMETHOD(Restore)(THIS) PURE

#define INTERFACE IDirectSoundBuffer
DECLARE_INTERFACE_(IDirectSoundBuffer, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID, LPVOID *) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    ZDOS_DSBUFFER_METHODS;
};
#undef INTERFACE

#define INTERFACE IDirectSoundBuffer8
DECLARE_INTERFACE_(IDirectSoundBuffer8, IDirectSoundBuffer) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID, LPVOID *) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    ZDOS_DSBUFFER_METHODS;
#endif
    STDMETHOD(SetFX)(THIS_ DWORD, LPDSEFFECTDESC, LPDWORD) PURE;
    STDMETHOD(AcquireResources)(THIS_ DWORD, DWORD, LPDWORD) PURE;
    STDMETHOD(GetObjectInPath)(THIS_ REFGUID, DWORD, REFGUID, LPVOID *) PURE;
};
#undef INTERFACE

#define INTERFACE IDirectSound3DListener
DECLARE_INTERFACE_(IDirectSound3DListener, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID, LPVOID *) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(GetAllParameters)(THIS_ LPDS3DLISTENER) PURE;
    STDMETHOD(GetDistanceFactor)(THIS_ D3DVALUE *) PURE;
    STDMETHOD(GetDopplerFactor)(THIS_ D3DVALUE *) PURE;
    STDMETHOD(GetOrientation)(THIS_ D3DVECTOR *, D3DVECTOR *) PURE;
    STDMETHOD(GetPosition)(THIS_ D3DVECTOR *) PURE;
    STDMETHOD(GetRolloffFactor)(THIS_ D3DVALUE *) PURE;
    STDMETHOD(GetVelocity)(THIS_ D3DVECTOR *) PURE;
    STDMETHOD(SetAllParameters)(THIS_ LPCDS3DLISTENER, DWORD) PURE;
    STDMETHOD(SetDistanceFactor)(THIS_ D3DVALUE, DWORD) PURE;
    STDMETHOD(SetDopplerFactor)(THIS_ D3DVALUE, DWORD) PURE;
    STDMETHOD(SetOrientation)(THIS_ D3DVALUE, D3DVALUE, D3DVALUE, D3DVALUE, D3DVALUE, D3DVALUE, DWORD) PURE;
    STDMETHOD(SetPosition)(THIS_ D3DVALUE, D3DVALUE, D3DVALUE, DWORD) PURE;
    STDMETHOD(SetRolloffFactor)(THIS_ D3DVALUE, DWORD) PURE;
    STDMETHOD(SetVelocity)(THIS_ D3DVALUE, D3DVALUE, D3DVALUE, DWORD) PURE;
    STDMETHOD(CommitDeferredSettings)(THIS) PURE;
};
#undef INTERFACE

#define INTERFACE IDirectSound3DBuffer
DECLARE_INTERFACE_(IDirectSound3DBuffer, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID, LPVOID *) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(GetAllParameters)(THIS_ LPDS3DBUFFER) PURE;
    STDMETHOD(GetConeAngles)(THIS_ LPDWORD, LPDWORD) PURE;
    STDMETHOD(GetConeOrientation)(THIS_ D3DVECTOR *) PURE;
    STDMETHOD(GetConeOutsideVolume)(THIS_ LPLONG) PURE;
    STDMETHOD(GetMaxDistance)(THIS_ D3DVALUE *) PURE;
    STDMETHOD(GetMinDistance)(THIS_ D3DVALUE *) PURE;
    STDMETHOD(GetMode)(THIS_ LPDWORD) PURE;
    STDMETHOD(GetPosition)(THIS_ D3DVECTOR *) PURE;
    STDMETHOD(GetVelocity)(THIS_ D3DVECTOR *) PURE;
    STDMETHOD(SetAllParameters)(THIS_ LPCDS3DBUFFER, DWORD) PURE;
    STDMETHOD(SetConeAngles)(THIS_ DWORD, DWORD, DWORD) PURE;
    STDMETHOD(SetConeOrientation)(THIS_ D3DVALUE, D3DVALUE, D3DVALUE, DWORD) PURE;
    STDMETHOD(SetConeOutsideVolume)(THIS_ LONG, DWORD) PURE;
    STDMETHOD(SetMaxDistance)(THIS_ D3DVALUE, DWORD) PURE;
    STDMETHOD(SetMinDistance)(THIS_ D3DVALUE, DWORD) PURE;
    STDMETHOD(SetMode)(THIS_ DWORD, DWORD) PURE;
    STDMETHOD(SetPosition)(THIS_ D3DVALUE, D3DVALUE, D3DVALUE, DWORD) PURE;
    STDMETHOD(SetVelocity)(THIS_ D3DVALUE, D3DVALUE, D3DVALUE, DWORD) PURE;
};
#undef INTERFACE

#define INTERFACE IDirectSoundNotify
DECLARE_INTERFACE_(IDirectSoundNotify, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID, LPVOID *) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(SetNotificationPositions)(THIS_ DWORD, LPCDSBPOSITIONNOTIFY) PURE;
};
#undef INTERFACE

#define INTERFACE IKsPropertySet
DECLARE_INTERFACE_(IKsPropertySet, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID, LPVOID *) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(Get)(THIS_ REFGUID, ULONG, LPVOID, ULONG, LPVOID, ULONG, PULONG) PURE;
    STDMETHOD(Set)(THIS_ REFGUID, ULONG, LPVOID, ULONG, LPVOID, ULONG) PURE;
    STDMETHOD(QuerySupport)(THIS_ REFGUID, ULONG, PULONG) PURE;
};
#undef INTERFACE

#define INTERFACE IDirectSoundCapture
DECLARE_INTERFACE_(IDirectSoundCapture, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID, LPVOID *) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(CreateCaptureBuffer)(THIS_ LPCDSCBUFFERDESC, LPDIRECTSOUNDCAPTUREBUFFER *, LPUNKNOWN) PURE;
    STDMETHOD(GetCaps)(THIS_ LPDSCCAPS) PURE;
    STDMETHOD(Initialize)(THIS_ LPCGUID) PURE;
};
#undef INTERFACE

#define INTERFACE IDirectSoundCaptureBuffer
DECLARE_INTERFACE_(IDirectSoundCaptureBuffer, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID, LPVOID *) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(GetCaps)(THIS_ LPDSCBCAPS) PURE;
    STDMETHOD(GetCurrentPosition)(THIS_ LPDWORD, LPDWORD) PURE;
    STDMETHOD(GetFormat)(THIS_ LPWAVEFORMATEX, DWORD, LPDWORD) PURE;
    STDMETHOD(GetStatus)(THIS_ LPDWORD) PURE;
    STDMETHOD(Initialize)(THIS_ LPDIRECTSOUNDCAPTURE, LPCDSCBUFFERDESC) PURE;
    STDMETHOD(Lock)(THIS_ DWORD, DWORD, LPVOID *, LPDWORD, LPVOID *, LPDWORD, DWORD) PURE;
    STDMETHOD(Start)(THIS_ DWORD) PURE;
    STDMETHOD(Stop)(THIS) PURE;
    STDMETHOD(Unlock)(THIS_ LPVOID, DWORD, LPVOID, DWORD) PURE;
};
#undef INTERFACE

/* THE METHODS AS MACROS: Windows' IInterface_Method(p, ...) */
#ifdef __cplusplus
#define ZDOS_DS_CALL(p, m, ...) (p)->m(__VA_ARGS__)
#else
#define ZDOS_DS_CALL(p, m, ...) (p)->lpVtbl->m(p, ##__VA_ARGS__)
#endif
#define IDirectSound_QueryInterface(p, a, b) ZDOS_DS_CALL(p, QueryInterface, a, b)
#define IDirectSound_AddRef(p) ZDOS_DS_CALL(p, AddRef)
#define IDirectSound_Release(p) ZDOS_DS_CALL(p, Release)
#define IDirectSound_CreateSoundBuffer(p, a, b, c) ZDOS_DS_CALL(p, CreateSoundBuffer, a, b, c)
#define IDirectSound_GetCaps(p, a) ZDOS_DS_CALL(p, GetCaps, a)
#define IDirectSound_DuplicateSoundBuffer(p, a, b) ZDOS_DS_CALL(p, DuplicateSoundBuffer, a, b)
#define IDirectSound_SetCooperativeLevel(p, a, b) ZDOS_DS_CALL(p, SetCooperativeLevel, a, b)
#define IDirectSound_Compact(p) ZDOS_DS_CALL(p, Compact)
#define IDirectSound_GetSpeakerConfig(p, a) ZDOS_DS_CALL(p, GetSpeakerConfig, a)
#define IDirectSound_SetSpeakerConfig(p, a) ZDOS_DS_CALL(p, SetSpeakerConfig, a)
#define IDirectSound_Initialize(p, a) ZDOS_DS_CALL(p, Initialize, a)
#define IDirectSound8_QueryInterface IDirectSound_QueryInterface
#define IDirectSound8_AddRef IDirectSound_AddRef
#define IDirectSound8_Release IDirectSound_Release
#define IDirectSound8_CreateSoundBuffer IDirectSound_CreateSoundBuffer
#define IDirectSound8_GetCaps IDirectSound_GetCaps
#define IDirectSound8_DuplicateSoundBuffer IDirectSound_DuplicateSoundBuffer
#define IDirectSound8_SetCooperativeLevel IDirectSound_SetCooperativeLevel
#define IDirectSound8_Compact IDirectSound_Compact
#define IDirectSound8_GetSpeakerConfig IDirectSound_GetSpeakerConfig
#define IDirectSound8_SetSpeakerConfig IDirectSound_SetSpeakerConfig
#define IDirectSound8_Initialize IDirectSound_Initialize
#define IDirectSound8_VerifyCertification(p, a) ZDOS_DS_CALL(p, VerifyCertification, a)

#define IDirectSoundBuffer_QueryInterface(p, a, b) ZDOS_DS_CALL(p, QueryInterface, a, b)
#define IDirectSoundBuffer_AddRef(p) ZDOS_DS_CALL(p, AddRef)
#define IDirectSoundBuffer_Release(p) ZDOS_DS_CALL(p, Release)
#define IDirectSoundBuffer_GetCaps(p, a) ZDOS_DS_CALL(p, GetCaps, a)
#define IDirectSoundBuffer_GetCurrentPosition(p, a, b) ZDOS_DS_CALL(p, GetCurrentPosition, a, b)
#define IDirectSoundBuffer_GetFormat(p, a, b, c) ZDOS_DS_CALL(p, GetFormat, a, b, c)
#define IDirectSoundBuffer_GetVolume(p, a) ZDOS_DS_CALL(p, GetVolume, a)
#define IDirectSoundBuffer_GetPan(p, a) ZDOS_DS_CALL(p, GetPan, a)
#define IDirectSoundBuffer_GetFrequency(p, a) ZDOS_DS_CALL(p, GetFrequency, a)
#define IDirectSoundBuffer_GetStatus(p, a) ZDOS_DS_CALL(p, GetStatus, a)
#define IDirectSoundBuffer_Initialize(p, a, b) ZDOS_DS_CALL(p, Initialize, a, b)
#define IDirectSoundBuffer_Lock(p, a, b, c, d, e, f, g) ZDOS_DS_CALL(p, Lock, a, b, c, d, e, f, g)
#define IDirectSoundBuffer_Play(p, a, b, c) ZDOS_DS_CALL(p, Play, a, b, c)
#define IDirectSoundBuffer_SetCurrentPosition(p, a) ZDOS_DS_CALL(p, SetCurrentPosition, a)
#define IDirectSoundBuffer_SetFormat(p, a) ZDOS_DS_CALL(p, SetFormat, a)
#define IDirectSoundBuffer_SetVolume(p, a) ZDOS_DS_CALL(p, SetVolume, a)
#define IDirectSoundBuffer_SetPan(p, a) ZDOS_DS_CALL(p, SetPan, a)
#define IDirectSoundBuffer_SetFrequency(p, a) ZDOS_DS_CALL(p, SetFrequency, a)
#define IDirectSoundBuffer_Stop(p) ZDOS_DS_CALL(p, Stop)
#define IDirectSoundBuffer_Unlock(p, a, b, c, d) ZDOS_DS_CALL(p, Unlock, a, b, c, d)
#define IDirectSoundBuffer_Restore(p) ZDOS_DS_CALL(p, Restore)
#define IDirectSoundBuffer8_QueryInterface IDirectSoundBuffer_QueryInterface
#define IDirectSoundBuffer8_AddRef IDirectSoundBuffer_AddRef
#define IDirectSoundBuffer8_Release IDirectSoundBuffer_Release
#define IDirectSoundBuffer8_GetCaps IDirectSoundBuffer_GetCaps
#define IDirectSoundBuffer8_GetCurrentPosition IDirectSoundBuffer_GetCurrentPosition
#define IDirectSoundBuffer8_GetFormat IDirectSoundBuffer_GetFormat
#define IDirectSoundBuffer8_GetVolume IDirectSoundBuffer_GetVolume
#define IDirectSoundBuffer8_GetPan IDirectSoundBuffer_GetPan
#define IDirectSoundBuffer8_GetFrequency IDirectSoundBuffer_GetFrequency
#define IDirectSoundBuffer8_GetStatus IDirectSoundBuffer_GetStatus
#define IDirectSoundBuffer8_Initialize IDirectSoundBuffer_Initialize
#define IDirectSoundBuffer8_Lock IDirectSoundBuffer_Lock
#define IDirectSoundBuffer8_Play IDirectSoundBuffer_Play
#define IDirectSoundBuffer8_SetCurrentPosition IDirectSoundBuffer_SetCurrentPosition
#define IDirectSoundBuffer8_SetFormat IDirectSoundBuffer_SetFormat
#define IDirectSoundBuffer8_SetVolume IDirectSoundBuffer_SetVolume
#define IDirectSoundBuffer8_SetPan IDirectSoundBuffer_SetPan
#define IDirectSoundBuffer8_SetFrequency IDirectSoundBuffer_SetFrequency
#define IDirectSoundBuffer8_Stop IDirectSoundBuffer_Stop
#define IDirectSoundBuffer8_Unlock IDirectSoundBuffer_Unlock
#define IDirectSoundBuffer8_Restore IDirectSoundBuffer_Restore
#define IDirectSoundBuffer8_SetFX(p, a, b, c) ZDOS_DS_CALL(p, SetFX, a, b, c)
#define IDirectSoundBuffer8_AcquireResources(p, a, b, c) ZDOS_DS_CALL(p, AcquireResources, a, b, c)
#define IDirectSoundBuffer8_GetObjectInPath(p, a, b, c, d) ZDOS_DS_CALL(p, GetObjectInPath, a, b, c, d)

#define IDirectSound3DListener_QueryInterface(p, a, b) ZDOS_DS_CALL(p, QueryInterface, a, b)
#define IDirectSound3DListener_AddRef(p) ZDOS_DS_CALL(p, AddRef)
#define IDirectSound3DListener_Release(p) ZDOS_DS_CALL(p, Release)
#define IDirectSound3DListener_GetAllParameters(p, a) ZDOS_DS_CALL(p, GetAllParameters, a)
#define IDirectSound3DListener_GetDistanceFactor(p, a) ZDOS_DS_CALL(p, GetDistanceFactor, a)
#define IDirectSound3DListener_GetDopplerFactor(p, a) ZDOS_DS_CALL(p, GetDopplerFactor, a)
#define IDirectSound3DListener_GetOrientation(p, a, b) ZDOS_DS_CALL(p, GetOrientation, a, b)
#define IDirectSound3DListener_GetPosition(p, a) ZDOS_DS_CALL(p, GetPosition, a)
#define IDirectSound3DListener_GetRolloffFactor(p, a) ZDOS_DS_CALL(p, GetRolloffFactor, a)
#define IDirectSound3DListener_GetVelocity(p, a) ZDOS_DS_CALL(p, GetVelocity, a)
#define IDirectSound3DListener_SetAllParameters(p, a, b) ZDOS_DS_CALL(p, SetAllParameters, a, b)
#define IDirectSound3DListener_SetDistanceFactor(p, a, b) ZDOS_DS_CALL(p, SetDistanceFactor, a, b)
#define IDirectSound3DListener_SetDopplerFactor(p, a, b) ZDOS_DS_CALL(p, SetDopplerFactor, a, b)
#define IDirectSound3DListener_SetOrientation(p, a, b, c, d, e, f, g) ZDOS_DS_CALL(p, SetOrientation, a, b, c, d, e, f, g)
#define IDirectSound3DListener_SetPosition(p, a, b, c, d) ZDOS_DS_CALL(p, SetPosition, a, b, c, d)
#define IDirectSound3DListener_SetRolloffFactor(p, a, b) ZDOS_DS_CALL(p, SetRolloffFactor, a, b)
#define IDirectSound3DListener_SetVelocity(p, a, b, c, d) ZDOS_DS_CALL(p, SetVelocity, a, b, c, d)
#define IDirectSound3DListener_CommitDeferredSettings(p) ZDOS_DS_CALL(p, CommitDeferredSettings)

#define IDirectSound3DBuffer_QueryInterface(p, a, b) ZDOS_DS_CALL(p, QueryInterface, a, b)
#define IDirectSound3DBuffer_AddRef(p) ZDOS_DS_CALL(p, AddRef)
#define IDirectSound3DBuffer_Release(p) ZDOS_DS_CALL(p, Release)
#define IDirectSound3DBuffer_GetAllParameters(p, a) ZDOS_DS_CALL(p, GetAllParameters, a)
#define IDirectSound3DBuffer_GetConeAngles(p, a, b) ZDOS_DS_CALL(p, GetConeAngles, a, b)
#define IDirectSound3DBuffer_GetConeOrientation(p, a) ZDOS_DS_CALL(p, GetConeOrientation, a)
#define IDirectSound3DBuffer_GetConeOutsideVolume(p, a) ZDOS_DS_CALL(p, GetConeOutsideVolume, a)
#define IDirectSound3DBuffer_GetMaxDistance(p, a) ZDOS_DS_CALL(p, GetMaxDistance, a)
#define IDirectSound3DBuffer_GetMinDistance(p, a) ZDOS_DS_CALL(p, GetMinDistance, a)
#define IDirectSound3DBuffer_GetMode(p, a) ZDOS_DS_CALL(p, GetMode, a)
#define IDirectSound3DBuffer_GetPosition(p, a) ZDOS_DS_CALL(p, GetPosition, a)
#define IDirectSound3DBuffer_GetVelocity(p, a) ZDOS_DS_CALL(p, GetVelocity, a)
#define IDirectSound3DBuffer_SetAllParameters(p, a, b) ZDOS_DS_CALL(p, SetAllParameters, a, b)
#define IDirectSound3DBuffer_SetConeAngles(p, a, b, c) ZDOS_DS_CALL(p, SetConeAngles, a, b, c)
#define IDirectSound3DBuffer_SetConeOrientation(p, a, b, c, d) ZDOS_DS_CALL(p, SetConeOrientation, a, b, c, d)
#define IDirectSound3DBuffer_SetConeOutsideVolume(p, a, b) ZDOS_DS_CALL(p, SetConeOutsideVolume, a, b)
#define IDirectSound3DBuffer_SetMaxDistance(p, a, b) ZDOS_DS_CALL(p, SetMaxDistance, a, b)
#define IDirectSound3DBuffer_SetMinDistance(p, a, b) ZDOS_DS_CALL(p, SetMinDistance, a, b)
#define IDirectSound3DBuffer_SetMode(p, a, b) ZDOS_DS_CALL(p, SetMode, a, b)
#define IDirectSound3DBuffer_SetPosition(p, a, b, c, d) ZDOS_DS_CALL(p, SetPosition, a, b, c, d)
#define IDirectSound3DBuffer_SetVelocity(p, a, b, c, d) ZDOS_DS_CALL(p, SetVelocity, a, b, c, d)

#define IDirectSoundNotify_QueryInterface(p, a, b) ZDOS_DS_CALL(p, QueryInterface, a, b)
#define IDirectSoundNotify_AddRef(p) ZDOS_DS_CALL(p, AddRef)
#define IDirectSoundNotify_Release(p) ZDOS_DS_CALL(p, Release)
#define IDirectSoundNotify_SetNotificationPositions(p, a, b) ZDOS_DS_CALL(p, SetNotificationPositions, a, b)

#define IKsPropertySet_QueryInterface(p, a, b) ZDOS_DS_CALL(p, QueryInterface, a, b)
#define IKsPropertySet_AddRef(p) ZDOS_DS_CALL(p, AddRef)
#define IKsPropertySet_Release(p) ZDOS_DS_CALL(p, Release)
#define IKsPropertySet_Get(p, a, b, c, d, e, f, g) ZDOS_DS_CALL(p, Get, a, b, c, d, e, f, g)
#define IKsPropertySet_Set(p, a, b, c, d, e, f) ZDOS_DS_CALL(p, Set, a, b, c, d, e, f)
#define IKsPropertySet_QuerySupport(p, a, b, c) ZDOS_DS_CALL(p, QuerySupport, a, b, c)

#define IDirectSoundCapture_QueryInterface(p, a, b) ZDOS_DS_CALL(p, QueryInterface, a, b)
#define IDirectSoundCapture_AddRef(p) ZDOS_DS_CALL(p, AddRef)
#define IDirectSoundCapture_Release(p) ZDOS_DS_CALL(p, Release)
#define IDirectSoundCapture_CreateCaptureBuffer(p, a, b, c) ZDOS_DS_CALL(p, CreateCaptureBuffer, a, b, c)
#define IDirectSoundCapture_GetCaps(p, a) ZDOS_DS_CALL(p, GetCaps, a)
#define IDirectSoundCapture_Initialize(p, a) ZDOS_DS_CALL(p, Initialize, a)
#define IDirectSoundCaptureBuffer_QueryInterface(p, a, b) ZDOS_DS_CALL(p, QueryInterface, a, b)
#define IDirectSoundCaptureBuffer_AddRef(p) ZDOS_DS_CALL(p, AddRef)
#define IDirectSoundCaptureBuffer_Release(p) ZDOS_DS_CALL(p, Release)
#define IDirectSoundCaptureBuffer_GetCaps(p, a) ZDOS_DS_CALL(p, GetCaps, a)
#define IDirectSoundCaptureBuffer_GetCurrentPosition(p, a, b) ZDOS_DS_CALL(p, GetCurrentPosition, a, b)
#define IDirectSoundCaptureBuffer_GetFormat(p, a, b, c) ZDOS_DS_CALL(p, GetFormat, a, b, c)
#define IDirectSoundCaptureBuffer_GetStatus(p, a) ZDOS_DS_CALL(p, GetStatus, a)
#define IDirectSoundCaptureBuffer_Initialize(p, a, b) ZDOS_DS_CALL(p, Initialize, a, b)
#define IDirectSoundCaptureBuffer_Lock(p, a, b, c, d, e, f, g) ZDOS_DS_CALL(p, Lock, a, b, c, d, e, f, g)
#define IDirectSoundCaptureBuffer_Start(p, a) ZDOS_DS_CALL(p, Start, a)
#define IDirectSoundCaptureBuffer_Stop(p) ZDOS_DS_CALL(p, Stop)
#define IDirectSoundCaptureBuffer_Unlock(p, a, b, c, d) ZDOS_DS_CALL(p, Unlock, a, b, c, d)

/* FUNCTIONS */
HRESULT WINAPI DirectSoundCreate(LPCGUID, LPDIRECTSOUND *, LPUNKNOWN);
HRESULT WINAPI DirectSoundCreate8(LPCGUID, LPDIRECTSOUND8 *, LPUNKNOWN);
HRESULT WINAPI DirectSoundEnumerateA(LPDSENUMCALLBACKA, LPVOID);
HRESULT WINAPI DirectSoundEnumerateW(LPDSENUMCALLBACKW, LPVOID);
HRESULT WINAPI DirectSoundCaptureCreate(LPCGUID, LPDIRECTSOUNDCAPTURE *, LPUNKNOWN);
HRESULT WINAPI DirectSoundCaptureCreate8(LPCGUID, LPDIRECTSOUNDCAPTURE8 *, LPUNKNOWN);
HRESULT WINAPI DirectSoundCaptureEnumerateA(LPDSENUMCALLBACKA, LPVOID);
HRESULT WINAPI DirectSoundCaptureEnumerateW(LPDSENUMCALLBACKW, LPVOID);
HRESULT WINAPI DirectSoundFullDuplexCreate(LPCGUID, LPCGUID, LPCDSCBUFFERDESC, LPCDSBUFFERDESC, HWND, DWORD,
                                           LPDIRECTSOUNDFULLDUPLEX *, LPDIRECTSOUNDCAPTUREBUFFER8 *,
                                           LPDIRECTSOUNDBUFFER8 *, LPUNKNOWN);
#define DirectSoundFullDuplexCreate8 DirectSoundFullDuplexCreate
HRESULT WINAPI GetDeviceID(LPCGUID, LPGUID);
#ifdef UNICODE
#define LPDSENUMCALLBACK LPDSENUMCALLBACKW
#define DirectSoundEnumerate DirectSoundEnumerateW
#define DirectSoundCaptureEnumerate DirectSoundCaptureEnumerateW
#else
#define LPDSENUMCALLBACK LPDSENUMCALLBACKA
#define DirectSoundEnumerate DirectSoundEnumerateA
#define DirectSoundCaptureEnumerate DirectSoundCaptureEnumerateA
#endif

#ifdef __cplusplus
}
#endif
