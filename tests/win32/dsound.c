/* DSOUND: DSOUND.ZDL as a game uses it: the device, a primary and a
   secondary buffer filled by a wrapping Lock, notifications, volume,
   pan and frequency, playing cursors, a duplicate, 3D, stopping; COM's
   way of making one. With a card or without */
#include <windows.h>
#include <dsound.h>
#include <stdio.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

#define fail(w) why("%s", w)

static int found, first_null;

static BOOL CALLBACK each(LPGUID id, LPCWSTR desc, LPCWSTR module, LPVOID ctx) {
    (void)desc, (void)module, (void)ctx;
    if (found++ == 0)
        first_null = id == NULL;
    return TRUE;
}

#define SIZE (44100 * 4) /* a second */

static const char *buffers(void) {
    if (DirectSoundEnumerateW(each, NULL) != DS_OK || found < 1 || !first_null)
        return fail("DirectSoundEnumerateW");
    LPDIRECTSOUND8 ds;
    if (DirectSoundCreate8(NULL, &ds, NULL) != DS_OK)
        return fail("DirectSoundCreate8");
    if (IDirectSound8_SetCooperativeLevel(ds, GetDesktopWindow(), DSSCL_PRIORITY) != DS_OK)
        return fail("SetCooperativeLevel");
    DSCAPS caps = {sizeof caps};
    if (IDirectSound8_GetCaps(ds, &caps) != DS_OK || !(caps.dwFlags & DSCAPS_SECONDARY16BIT) ||
        caps.dwMaxSecondarySampleRate < 44100)
        return fail("GetCaps");

    /* THE PRIMARY BUFFER: its format, a listener */
    DSBUFFERDESC pd = {sizeof pd, DSBCAPS_PRIMARYBUFFER | DSBCAPS_CTRL3D};
    LPDIRECTSOUNDBUFFER prim;
    if (IDirectSound8_CreateSoundBuffer(ds, &pd, &prim, NULL) != DS_OK)
        return fail("primary");
    WAVEFORMATEX wf = {WAVE_FORMAT_PCM, 2, 44100, 44100 * 4, 4, 16, 0};
    if (IDirectSoundBuffer_SetFormat(prim, &wf) != DS_OK)
        return fail("SetFormat");
    LPDIRECTSOUND3DLISTENER lis;
    if (IDirectSoundBuffer_QueryInterface(prim, &IID_IDirectSound3DListener, (void **)&lis) != DS_OK)
        return fail("listener");

    /* A SECONDARY BUFFER, filled by a wrapping Lock */
    DSBUFFERDESC bd = {sizeof bd, DSBCAPS_CTRLVOLUME | DSBCAPS_CTRLPAN | DSBCAPS_CTRLFREQUENCY |
                                      DSBCAPS_CTRLPOSITIONNOTIFY | DSBCAPS_GETCURRENTPOSITION2 | DSBCAPS_GLOBALFOCUS,
                       SIZE, 0, &wf};
    LPDIRECTSOUNDBUFFER buf;
    if (IDirectSound8_CreateSoundBuffer(ds, &bd, &buf, NULL) != DS_OK)
        return fail("CreateSoundBuffer");
    LPDIRECTSOUNDBUFFER8 buf8;
    if (IDirectSoundBuffer_QueryInterface(buf, &IID_IDirectSoundBuffer8, (void **)&buf8) != DS_OK)
        return fail("IDirectSoundBuffer8");
    IDirectSoundBuffer8_Release(buf8);
    void *p1, *p2;
    DWORD n1, n2;
    if (IDirectSoundBuffer_Lock(buf, SIZE - 4000, 8000, &p1, &n1, &p2, &n2, 0) != DS_OK || n1 != 4000 ||
        n2 != 4000 || !p2)
        return fail("Lock (wrapping)");
    IDirectSoundBuffer_Unlock(buf, p1, n1, p2, n2);
    if (IDirectSoundBuffer_Lock(buf, 0, 0, &p1, &n1, &p2, &n2, DSBLOCK_ENTIREBUFFER) != DS_OK || n1 != SIZE)
        return fail("Lock");
    short *s = p1;
    /* a 441 Hz square wave: */
    for (DWORD i = 0; i < SIZE / 2; i += 2)
        s[i] = s[i + 1] = (short)((i / 2 % 100 < 50) ? 3000 : -3000);
    IDirectSoundBuffer_Unlock(buf, p1, n1, NULL, 0);
    WAVEFORMATEX got;
    DWORD gotn;
    if (IDirectSoundBuffer_GetFormat(buf, &got, sizeof got, &gotn) != DS_OK || got.nSamplesPerSec != 44100 ||
        got.nChannels != 2)
        return fail("GetFormat");

    /* A NOTIFICATION a tenth of a second in */
    LPDIRECTSOUNDNOTIFY note;
    if (IDirectSoundBuffer_QueryInterface(buf, &IID_IDirectSoundNotify, (void **)&note) != DS_OK)
        return fail("IDirectSoundNotify");
    HANDLE ev = CreateEventW(NULL, FALSE, FALSE, NULL), stop = CreateEventW(NULL, FALSE, FALSE, NULL);
    DSBPOSITIONNOTIFY pn[2] = {{SIZE / 10, ev}, {DSBPN_OFFSETSTOP, stop}};
    if (IDirectSoundNotify_SetNotificationPositions(note, 2, pn) != DS_OK)
        return fail("SetNotificationPositions");
    IDirectSoundNotify_Release(note);

    /* PLAYING: the cursors move */
    if (IDirectSoundBuffer_SetVolume(buf, -600) != DS_OK || IDirectSoundBuffer_SetPan(buf, 2000) != DS_OK ||
        IDirectSoundBuffer_SetFrequency(buf, 48000) != DS_OK)
        return fail("SetVolume/SetPan/SetFrequency");
    LONG vol, pan;
    DWORD freq;
    if (IDirectSoundBuffer_GetVolume(buf, &vol) != DS_OK || vol != -600 || IDirectSoundBuffer_GetPan(buf, &pan) != DS_OK ||
        pan != 2000 || IDirectSoundBuffer_GetFrequency(buf, &freq) != DS_OK || freq != 48000)
        return fail("GetVolume/GetPan/GetFrequency");
    IDirectSoundBuffer_SetFrequency(buf, DSBFREQUENCY_ORIGINAL);
    if (IDirectSoundBuffer_GetFrequency(buf, &freq) != DS_OK || freq != 44100)
        return fail("DSBFREQUENCY_ORIGINAL");
    if (IDirectSoundBuffer_Play(buf, 0, 0, DSBPLAY_LOOPING) != DS_OK)
        return fail("Play");
    DWORD status;
    if (IDirectSoundBuffer_GetStatus(buf, &status) != DS_OK || !(status & DSBSTATUS_PLAYING) ||
        !(status & DSBSTATUS_LOOPING))
        return fail("GetStatus");
    DWORD play0, write0, play1, write1;
    IDirectSoundBuffer_GetCurrentPosition(buf, &play0, &write0);
    if (WaitForSingleObject(ev, 2000) != WAIT_OBJECT_0)
        return fail("notification");
    Sleep(200);
    IDirectSoundBuffer_GetCurrentPosition(buf, &play1, &write1);
    if (play1 <= play0 || play1 - play0 < SIZE / 10 || play1 >= SIZE || write1 >= SIZE)
        return fail("GetCurrentPosition");

    /* A DUPLICATE: the same samples, its own state */
    LPDIRECTSOUNDBUFFER dup;
    if (IDirectSound8_DuplicateSoundBuffer(ds, buf, &dup) != DS_OK)
        return fail("DuplicateSoundBuffer");
    if (IDirectSoundBuffer_GetStatus(dup, &status) != DS_OK || status & DSBSTATUS_PLAYING)
        return fail("duplicate's status");
    if (IDirectSoundBuffer_Play(dup, 0, 0, 0) != DS_OK)
        return fail("duplicate Play");

    /* 3D: a mono buffer to the listener's right */
    WAVEFORMATEX mono = {WAVE_FORMAT_PCM, 1, 22050, 22050 * 2, 2, 16, 0};
    DSBUFFERDESC td = {sizeof td, DSBCAPS_CTRL3D | DSBCAPS_CTRLVOLUME, 22050, 0, &mono};
    LPDIRECTSOUNDBUFFER b3;
    if (IDirectSound8_CreateSoundBuffer(ds, &td, &b3, NULL) != DS_OK)
        return fail("3D buffer");
    LPDIRECTSOUND3DBUFFER d3;
    if (IDirectSoundBuffer_QueryInterface(b3, &IID_IDirectSound3DBuffer, (void **)&d3) != DS_OK)
        return fail("IDirectSound3DBuffer");
    IDirectSound3DBuffer_SetPosition(d3, 5.0f, 0.0f, 1.0f, DS3D_IMMEDIATE);
    IDirectSound3DBuffer_SetMinDistance(d3, 2.0f, DS3D_DEFERRED);
    IDirectSound3DListener_SetPosition(lis, 1.0f, 0.0f, 0.0f, DS3D_DEFERRED);
    IDirectSound3DListener_SetRolloffFactor(lis, 2.0f, DS3D_DEFERRED);
    if (IDirectSound3DListener_CommitDeferredSettings(lis) != DS_OK)
        return fail("CommitDeferredSettings");
    D3DVECTOR v;
    D3DVALUE dist, roll;
    if (IDirectSound3DBuffer_GetPosition(d3, &v) != DS_OK || v.x != 5.0f || v.z != 1.0f ||
        IDirectSound3DBuffer_GetMinDistance(d3, &dist) != DS_OK || dist != 2.0f)
        return fail("3D buffer's values");
    if (IDirectSound3DListener_GetPosition(lis, &v) != DS_OK || v.x != 1.0f ||
        IDirectSound3DListener_GetRolloffFactor(lis, &roll) != DS_OK || roll != 2.0f)
        return fail("listener's values");
    if (IDirectSoundBuffer_Play(b3, 0, 0, DSBPLAY_LOOPING) != DS_OK)
        return fail("3D Play");
    Sleep(50);
    IDirectSound3DBuffer_Release(d3);

    /* STOPPING: the stop event, the buffer still */
    if (IDirectSoundBuffer_Stop(buf) != DS_OK || WaitForSingleObject(stop, 1000) != WAIT_OBJECT_0)
        return fail("Stop");
    IDirectSoundBuffer_GetCurrentPosition(buf, &play0, NULL);
    Sleep(50);
    IDirectSoundBuffer_GetCurrentPosition(buf, &play1, NULL);
    if (play0 != play1 || IDirectSoundBuffer_GetStatus(buf, &status) != DS_OK || status & DSBSTATUS_PLAYING)
        return fail("stopped");

    /* RELEASED TO NOTHING */
    if (IDirectSoundBuffer_Release(b3) != 0 || IDirectSoundBuffer_Release(dup) != 0 ||
        IDirectSoundBuffer_Release(buf) != 0)
        return fail("Release (buffers)");
    IDirectSound3DListener_Release(lis);
    IDirectSoundBuffer_Release(prim);
    if (IDirectSound8_Release(ds) != 0)
        return fail("Release (device)");

    /* COM'S WAY: an uninitialized device */
    CoInitialize(NULL);
    LPDIRECTSOUND8 co;
    if (CoCreateInstance(&CLSID_DirectSound8, NULL, CLSCTX_INPROC_SERVER, &IID_IDirectSound8, (void **)&co) != S_OK)
        return fail("CoCreateInstance");
    if (IDirectSound8_GetCaps(co, &caps) != DSERR_UNINITIALIZED || IDirectSound8_Initialize(co, NULL) != DS_OK ||
        IDirectSound8_GetCaps(co, &caps) != DS_OK)
        return fail("Initialize");
    IDirectSound8_Release(co);
    CoUninitialize();
    return NULL;
}

static const struct wt_case cases[] = {CASE(buffers)};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    return wt_main("DSOUND", cases, COUNT(cases));
}
