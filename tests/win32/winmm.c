/* WINMM: WINMM.ZDL as games and players use it. Timers (a periodic
   one, its resolution), wave output and input (or the errors with no
   device), RIFF files by mmio, PCM by ACM, MIDI out
   and streams, MCI's sequencer and strings */
#include <windows.h>
#include <mmsystem.h>
#include <msacm.h>
#include <stdlib.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

/* TIMERS: the clock, its resolution, a periodic callback */
static volatile LONG fired;

static void CALLBACK on_time(UINT id, UINT msg, DWORD_PTR user, DWORD_PTR a, DWORD_PTR b) {
    (void)id, (void)msg, (void)user, (void)a, (void)b;
    InterlockedIncrement(&fired);
}

static const char *timers(void) {
    TIMECAPS tc;
    CHECK(timeGetDevCaps(&tc, sizeof tc) == TIMERR_NOERROR && tc.wPeriodMin >= 1 && tc.wPeriodMin <= tc.wPeriodMax, "timeGetDevCaps");
    CHECK(timeBeginPeriod(1) == TIMERR_NOERROR, "timeBeginPeriod");
    DWORD t0 = timeGetTime();
    Sleep(30);
    DWORD dt = timeGetTime() - t0;
    CHECK(dt >= 25 && dt < 500, "timeGetTime over a 30 ms sleep: %lu", (unsigned long)dt);
    UINT id = timeSetEvent(10, 1, on_time, 0, TIME_PERIODIC | TIME_CALLBACK_FUNCTION);
    CHECK(id != 0, "timeSetEvent");
    Sleep(200);
    CHECK(timeKillEvent(id) == TIMERR_NOERROR, "timeKillEvent");
    LONG n = fired;
    CHECK(n >= 8 && n <= 30, "a 10 ms timer fired %ld times in 200 ms", n);
    Sleep(50);
    CHECK(fired == n, "a timer after its kill");
    CHECK(timeEndPeriod(1) == TIMERR_NOERROR, "timeEndPeriod");
    MMTIME mt = {TIME_MS};
    CHECK(timeGetSystemTime(&mt, sizeof mt) == TIMERR_NOERROR && mt.wType == TIME_MS, "timeGetSystemTime");
    return NULL;
}

/* WAVE OUTPUT: 100 ms of a tone, played through; or no device */
static const char *wave_out(void) {
    UINT devs = waveOutGetNumDevs();
    WAVEOUTCAPSA caps;
    MMRESULT r = waveOutGetDevCapsA(0, &caps, sizeof caps);
    CHECK((devs == 0) == (r != MMSYSERR_NOERROR), "waveOutGetDevCapsA agrees with the count");
    WAVEINCAPSA wc;
    CHECK((waveInGetNumDevs() == 0) == (waveInGetDevCapsA(0, &wc, sizeof wc) == MMSYSERR_BADDEVICEID),
          "waveInGetDevCapsA agrees with the count");
    WAVEFORMATEX wf = {WAVE_FORMAT_PCM, 1, 22050, 44100, 2, 16, 0};
    HWAVEOUT h = NULL;
    HANDLE ev = CreateEventA(NULL, FALSE, FALSE, NULL);
    r = waveOutOpen(&h, WAVE_MAPPER, &wf, (DWORD_PTR)ev, 0, CALLBACK_EVENT);
    if (devs == 0) {
        CHECK(r != MMSYSERR_NOERROR && r != MMSYSERR_INVALPARAM, "waveOutOpen without a device: %u", r);
        CHECK(!PlaySoundA("C:\\NO\\SUCH.WAV", NULL, SND_FILENAME | SND_NODEFAULT | SND_SYNC), "PlaySoundA of nothing");
        return NULL;
    }
    CHECK(r == MMSYSERR_NOERROR, "waveOutOpen %u", r);
    WaitForSingleObject(ev, 0); /* WOM_OPEN's */
    static short tone[2205];
    for (int i = 0; i < 2205; i++)
        tone[i] = (short)((i / 25) % 2 ? 3000 : -3000);
    WAVEHDR hdr;
    memset(&hdr, 0, sizeof hdr);
    hdr.lpData = (LPSTR)tone;
    hdr.dwBufferLength = sizeof tone;
    CHECK(waveOutPrepareHeader(h, &hdr, sizeof hdr) == 0 && waveOutWrite(h, &hdr, sizeof hdr) == 0, "waveOutWrite");
    DWORD t0 = GetTickCount();
    while (!(hdr.dwFlags & WHDR_DONE) && GetTickCount() - t0 < 3000)
        WaitForSingleObject(ev, 100);
    CHECK(hdr.dwFlags & WHDR_DONE, "the buffer never done");
    MMTIME pos = {TIME_BYTES};
    CHECK(waveOutGetPosition(h, &pos, sizeof pos) == 0, "waveOutGetPosition");
    CHECK(waveOutUnprepareHeader(h, &hdr, sizeof hdr) == 0 && waveOutReset(h) == 0 && waveOutClose(h) == 0, "waveOutClose");
    CloseHandle(ev);
    return NULL;
}

/* WAVE INPUT: buffers filled in order, in three formats; one cut
   short by waveInStop, the rest given back by waveInReset */
static const char *wave_in(void) {
    UINT devs = waveInGetNumDevs();
    WAVEFORMATEX wf = {WAVE_FORMAT_PCM, 1, 22050, 44100, 2, 16, 0};
    HWAVEIN h = NULL;
    if (devs == 0) {
        CHECK(waveInOpen(&h, WAVE_MAPPER, &wf, 0, 0, CALLBACK_NULL) != MMSYSERR_NOERROR, "waveInOpen without a device");
        return NULL;
    }
    CHECK(waveInOpen(NULL, devs, &wf, 0, 0, WAVE_FORMAT_QUERY) == MMSYSERR_BADDEVICEID, "waveInOpen past the last device");
    static const struct { WORD tag, channels, bits; DWORD rate; } formats[] = {
        {WAVE_FORMAT_PCM, 1, 16, 22050}, {WAVE_FORMAT_PCM, 2, 24, 48000}, {WAVE_FORMAT_PCM, 1, 8, 11025}};
    static char data[4][48000 * 6 / 20]; /* 50 ms each at most */
    for (int k = 0; k < 3; k++) {
        wf.wFormatTag = formats[k].tag;
        wf.nChannels = formats[k].channels;
        wf.wBitsPerSample = formats[k].bits;
        wf.nSamplesPerSec = formats[k].rate;
        wf.nBlockAlign = (WORD)(wf.nChannels * wf.wBitsPerSample / 8);
        wf.nAvgBytesPerSec = wf.nSamplesPerSec * wf.nBlockAlign;
        HANDLE ev = CreateEventA(NULL, FALSE, FALSE, NULL);
        CHECK(waveInOpen(&h, k ? 0 : WAVE_MAPPER, &wf, (DWORD_PTR)ev, 0, CALLBACK_EVENT) == MMSYSERR_NOERROR, "waveInOpen %d", k);
        DWORD size = wf.nSamplesPerSec / 20 * wf.nBlockAlign;
        WAVEHDR hdr[4];
        memset(hdr, 0, sizeof hdr);
        CHECK(waveInAddBuffer(h, &hdr[0], sizeof hdr[0]) == WAVERR_UNPREPARED, "waveInAddBuffer unprepared");
        for (int i = 0; i < 4; i++) {
            hdr[i].lpData = data[i];
            hdr[i].dwBufferLength = i < 3 ? size : sizeof data[3] / wf.nBlockAlign * wf.nBlockAlign;
            CHECK(waveInPrepareHeader(h, &hdr[i], sizeof hdr[i]) == 0, "waveInPrepareHeader");
            CHECK(i == 3 || waveInAddBuffer(h, &hdr[i], sizeof hdr[i]) == 0, "waveInAddBuffer");
        }
        Sleep(100);
        CHECK(!(hdr[0].dwFlags & WHDR_DONE), "a buffer filled before waveInStart");
        DWORD t0 = GetTickCount();
        CHECK(waveInStart(h) == 0, "waveInStart");
        while (!(hdr[1].dwFlags & WHDR_DONE) && GetTickCount() - t0 < 3000)
            WaitForSingleObject(ev, 50);
        DWORD took = GetTickCount() - t0;
        CHECK((hdr[0].dwFlags & WHDR_DONE) && (hdr[1].dwFlags & WHDR_DONE), "format %d: two buffers not filled", k);
        CHECK(hdr[0].dwBytesRecorded == size && hdr[1].dwBytesRecorded == size, "dwBytesRecorded %lu of %lu",
              (unsigned long)hdr[0].dwBytesRecorded, (unsigned long)size);
        CHECK(took >= 60 && took < 1000, "100 ms recorded in %lu ms", (unsigned long)took);
        CHECK(waveInAddBuffer(h, &hdr[3], sizeof hdr[3]) == 0 && waveInClose(h) == WAVERR_STILLPLAYING, "waveInClose with buffers");
        CHECK(waveInStop(h) == 0, "waveInStop");
        Sleep(100);
        CHECK(hdr[3].dwFlags & WHDR_INQUEUE, "waveInStop gave back a buffer not begun");
        CHECK(waveInReset(h) == 0 && (hdr[2].dwFlags & WHDR_DONE) && (hdr[3].dwFlags & WHDR_DONE), "waveInReset");
        for (int i = 0; i < 4; i++)
            CHECK(waveInUnprepareHeader(h, &hdr[i], sizeof hdr[i]) == 0, "waveInUnprepareHeader");
        CHECK(waveInClose(h) == 0, "waveInClose");
        CloseHandle(ev);
    }
    return NULL;
}

/* MMIO: a RIFF file by chunks; 20000 bytes through the buffer */
static const char *mmio(void) {
    char wav[MAX_PATH];
    beside(wav, "MMTEST.WAV");
    HMMIO f = mmioOpenA(wav, NULL, MMIO_CREATE | MMIO_READWRITE);
    CHECK(f != NULL, "mmioOpenA create");
    MMCKINFO riff = {0}, ck = {0};
    riff.fccType = mmioFOURCC('W', 'A', 'V', 'E');
    mmioCreateChunk(f, &riff, MMIO_CREATERIFF);
    ck.ckid = mmioFOURCC('f', 'm', 't', ' ');
    mmioCreateChunk(f, &ck, 0);
    mmioWrite(f, "abc", 3);
    mmioAscend(f, &ck, 0);
    mmioAscend(f, &riff, 0);
    mmioClose(f, 0);
    f = mmioOpenA(wav, NULL, MMIO_READ);
    MMCKINFO pr = {0}, pc = {0};
    pr.fccType = mmioFOURCC('W', 'A', 'V', 'E');
    pc.ckid = mmioFOURCC('f', 'm', 't', ' ');
    char data[4] = {0};
    CHECK(f && mmioDescend(f, &pr, NULL, MMIO_FINDRIFF) == 0 && pr.cksize == 4 + 8 + 4 && mmioDescend(f, &pc, &pr, MMIO_FINDCHUNK) == 0 &&
              pc.cksize == 3 && mmioRead(f, data, 3) == 3 && strcmp(data, "abc") == 0,
          "a RIFF file read back: %s", data);
    mmioClose(f, 0);
    DeleteFileA(wav);
    char path[MAX_PATH];
    beside(path, "MMTEST.BIN");
    f = mmioOpenA(path, NULL, MMIO_CREATE | MMIO_WRITE | MMIO_ALLOCBUF);
    CHECK(f != NULL, "mmioOpenA to write");
    MMIOINFO mi;
    CHECK(mmioGetInfo(f, &mi, 0) == 0 && mi.pchBuffer && mi.cchBuffer == MMIO_DEFAULTBUFFER, "mmioGetInfo");
    for (int i = 0; i < 20000; i++) {
        if (mi.pchNext == mi.pchEndWrite) {
            mi.dwFlags |= MMIO_DIRTY;
            CHECK(mmioAdvance(f, &mi, MMIO_WRITE) == 0, "mmioAdvance write");
        }
        *mi.pchNext++ = (char)(i * 7);
    }
    mi.dwFlags |= MMIO_DIRTY;
    CHECK(mmioSetInfo(f, &mi, 0) == 0 && mmioClose(f, 0) == 0, "mmioSetInfo, mmioClose");
    f = mmioOpenA(path, NULL, MMIO_READ | MMIO_ALLOCBUF);
    CHECK(f && mmioGetInfo(f, &mi, 0) == 0, "mmioOpenA to read");
    int got = 0;
    for (;;) {
        if (mi.pchNext == mi.pchEndRead) {
            CHECK(mmioAdvance(f, &mi, MMIO_READ) == 0, "mmioAdvance read");
            if (mi.pchNext == mi.pchEndRead)
                break;
        }
        CHECK(*mi.pchNext++ == (char)(got * 7), "mmio's data at %d", got);
        got++;
    }
    mmioSetInfo(f, &mi, 0);
    CHECK(got == 20000 && mmioSeek(f, 0, SEEK_END) == 20000, "mmio's length %d", got);
    mmioClose(f, 0);
    DeleteFileA(path);
    return NULL;
}

/* ACM: 16-bit stereo 22050 Hz to 8-bit mono 11025 Hz; PCM's formats */
static int found_cd;

static BOOL CALLBACK on_format(HACMDRIVERID id, LPACMFORMATDETAILSA d, DWORD_PTR inst, DWORD support) {
    (void)inst, (void)support;
    WAVEFORMATEX *f = d->pwfx;
    if (id && f->wFormatTag == WAVE_FORMAT_PCM && f->nSamplesPerSec == 44100 && f->wBitsPerSample == 16 && f->nChannels == 2 &&
        f->nBlockAlign == 4 && f->nAvgBytesPerSec == 176400)
        found_cd = 1;
    return TRUE;
}

static const char *acm(void) {
    WAVEFORMATEX in = {WAVE_FORMAT_PCM, 2, 22050, 22050 * 4, 4, 16, 0}, outf = {0};
    outf.nChannels = 1;
    outf.nSamplesPerSec = 11025;
    outf.wBitsPerSample = 8;
    CHECK(acmFormatSuggest(NULL, &in, &outf, sizeof outf,
                           ACM_FORMATSUGGESTF_NCHANNELS | ACM_FORMATSUGGESTF_NSAMPLESPERSEC | ACM_FORMATSUGGESTF_WBITSPERSAMPLE) == 0 &&
              outf.nBlockAlign == 1 && outf.nAvgBytesPerSec == 11025,
          "acmFormatSuggest");
    WAVEFORMATEX mp3 = {0x55, 2, 44100, 16000, 1, 0, 0};
    WAVEFORMATEX pcm_out = {0};
    CHECK(acmFormatSuggest(NULL, &mp3, &pcm_out, sizeof pcm_out, 0) == ACMERR_NOTPOSSIBLE, "acmFormatSuggest from MP3");
    HACMSTREAM st;
    CHECK(acmStreamOpen(&st, NULL, &in, &outf, NULL, 0, 0, 0) == 0, "acmStreamOpen");
    short src16[8] = {1000, 3000, -1000, -3000, 0x7f00, 0x7f00, 5, 7};
    BYTE dst8[8] = {0};
    DWORD need = 0;
    CHECK(acmStreamSize(st, sizeof src16, &need, ACM_STREAMSIZEF_SOURCE) == 0 && need == 2, "acmStreamSize");
    ACMSTREAMHEADER ah = {sizeof ah};
    ah.pbSrc = (LPBYTE)src16;
    ah.cbSrcLength = sizeof src16;
    ah.pbDst = dst8;
    ah.cbDstLength = sizeof dst8;
    CHECK(acmStreamPrepareHeader(st, &ah, 0) == 0 && acmStreamConvert(st, &ah, 0) == 0 && ah.cbDstLengthUsed == 2 &&
              dst8[0] == 128 + (2000 >> 8) && dst8[1] == 128 + (0x7f00 >> 8),
          "acmStreamConvert");
    acmStreamUnprepareHeader(st, &ah, 0);
    acmStreamClose(st, 0);
    ACMFORMATTAGDETAILSA tag;
    memset(&tag, 0, sizeof tag);
    tag.cbStruct = sizeof tag;
    tag.dwFormatTag = WAVE_FORMAT_PCM;
    CHECK(acmFormatTagDetailsA(NULL, &tag, ACM_FORMATTAGDETAILSF_FORMATTAG) == 0 && strcmp(tag.szFormatTag, "PCM") == 0,
          "acmFormatTagDetailsA");
    WAVEFORMATEX wfx;
    memset(&wfx, 0, sizeof wfx);
    wfx.wFormatTag = WAVE_FORMAT_PCM;
    ACMFORMATDETAILSA fd;
    memset(&fd, 0, sizeof fd);
    fd.cbStruct = sizeof fd;
    fd.pwfx = &wfx;
    fd.cbwfx = sizeof wfx;
    fd.dwFormatTag = WAVE_FORMAT_PCM;
    CHECK(acmFormatEnumA(NULL, &fd, on_format, 0, 0) == 0 && found_cd, "acmFormatEnumA");
    return NULL;
}

/* MCI'S STRINGS: parsing and errors, with or without a device */
static const char *mci_strings(void) {
    char ret[128];
    CHECK(mciSendStringA("", ret, sizeof ret, NULL) == MCIERR_MISSING_COMMAND_STRING, "an empty string");
    CHECK(mciSendStringA("status nosuch mode", ret, sizeof ret, NULL) == MCIERR_INVALID_DEVICE_NAME, "an unknown device");
    CHECK(mciSendStringA("open \"song.mid", ret, sizeof ret, NULL) == MCIERR_NO_CLOSING_QUOTE, "a closing quote");
    CHECK(mciSendStringA("open clip.wav alias w", ret, sizeof ret, NULL) == MCIERR_CANNOT_LOAD_DRIVER, "another device type");
    CHECK(mciSendStringA("open nosuch.mid alias m", ret, sizeof ret, NULL) != 0, "a missing file opened");
    CHECK(mciGetDeviceIDA("nosuch") == 0 && mciGetDeviceIDA("all") == MCI_ALL_DEVICE_ID, "mciGetDeviceIDA");
    CHECK(mciGetErrorStringA(MCIERR_FILE_NOT_FOUND, ret, sizeof ret) && ret[0], "mciGetErrorStringA");
    CHECK(mciGetErrorStringA(274, ret, sizeof ret) && ret[0], "MCIERR_UNSUPPORTED_FUNCTION's text");
    CHECK(!mciGetErrorStringA(9999, ret, sizeof ret), "an unknown error's text");
    CHECK(mciSendCommandA(5, MCI_STOP, 0, 0) == MCIERR_INVALID_DEVICE_ID, "a bad device ID");
    CHECK(mciSendStringA("close all", NULL, 0, NULL) == 0, "close all");
    HMIDIIN in;
    CHECK(midiInGetNumDevs() == 0 && midiInOpen(&in, 0, 0, 0, 0) == MMSYSERR_BADDEVICEID, "no MIDI input");
    return NULL;
}

/* MIDI: out, a stream, the sequencer (a synthesizer there), or the
   errors without one */
static const unsigned char song[] = {
    'M', 'T', 'h', 'd', 0, 0, 0, 6, 0, 0, 0, 1, 0, 96, 'M', 'T', 'r', 'k', 0, 0, 0, 15,
    0x00, 0xC0, 0x00,       /* program 0 */
    0x00, 0x90, 0x3C, 0x64, /* note on */
    0x60, 0x80, 0x3C, 0x00, /* note off a quarter later */
    0x00, 0xFF, 0x2F, 0x00, /* end */
};

static const char *midi_out(void) {
    if (midiOutGetNumDevs() == 0) {
        HMIDIOUT h = (HMIDIOUT)1;
        CHECK(midiOutOpen(&h, 0, 0, 0, CALLBACK_NULL) == MMSYSERR_NODRIVER && !h, "midiOutOpen without a device");
        MIDIOUTCAPSA caps;
        CHECK(midiOutGetDevCapsA(0, &caps, sizeof caps) == MMSYSERR_NODRIVER, "caps without a device");
        HMIDISTRM s;
        UINT dev = 0;
        CHECK(midiStreamOpen(&s, &dev, 1, 0, 0, CALLBACK_NULL) == MMSYSERR_NODRIVER, "midiStreamOpen without a device");
        CHECK(midiOutShortMsg((HMIDIOUT)16, 0x403C90) == MMSYSERR_INVALHANDLE, "a bad handle");
        return NULL;
    }
    CHECK(midiOutGetNumDevs() == 1, "midiOutGetNumDevs");
    MIDIOUTCAPSA caps;
    CHECK(midiOutGetDevCapsA(0, &caps, sizeof caps) == 0 && caps.wTechnology == MOD_SWSYNTH && (caps.dwSupport & MIDICAPS_STREAM) &&
              caps.szPname[0],
          "midiOutGetDevCapsA");
    HMIDIOUT h;
    CHECK(midiOutOpen(&h, MIDI_MAPPER, 0, 0, CALLBACK_NULL) == 0, "midiOutOpen");
    CHECK(midiOutShortMsg(h, 0x0000C0) == 0 && midiOutShortMsg(h, 0x643C90) == 0 && midiOutShortMsg(h, 0x6440) == 0,
          "midiOutShortMsg, running status");
    DWORD v = 0;
    CHECK(midiOutSetVolume(h, 0x80008000) == 0 && midiOutGetVolume(h, &v) == 0 && v == 0x80008000, "the volume");
    static char gm[] = {(char)0xF0, 0x7E, 0x7F, 0x09, 0x01, (char)0xF7};
    MIDIHDR x;
    memset(&x, 0, sizeof x);
    x.lpData = gm;
    x.dwBufferLength = sizeof gm;
    CHECK(midiOutLongMsg(h, &x, sizeof x) == MIDIERR_UNPREPARED, "an unprepared long message");
    CHECK(midiOutPrepareHeader(h, &x, sizeof x) == 0 && midiOutLongMsg(h, &x, sizeof x) == 0 && (x.dwFlags & MHDR_DONE),
          "midiOutLongMsg");
    midiOutUnprepareHeader(h, &x, sizeof x);
    Sleep(200);
    midiOutShortMsg(h, 0x003C80);
    CHECK(midiOutReset(h) == 0 && midiOutClose(h) == 0, "midiOutClose");
    /* a stream: note on, off 48 ticks later (a callback), 48 more */
    HANDLE ev = CreateEventA(NULL, FALSE, FALSE, NULL);
    HMIDISTRM s;
    UINT dev = 0;
    CHECK(midiStreamOpen(&s, &dev, 1, (DWORD_PTR)ev, 0, CALLBACK_EVENT) == 0, "midiStreamOpen");
    WaitForSingleObject(ev, 0);
    MIDIPROPTIMEDIV td = {sizeof td, 96};
    CHECK(midiStreamProperty(s, (LPBYTE)&td, MIDIPROP_SET | MIDIPROP_TIMEDIV) == 0, "midiStreamProperty set");
    MIDIPROPTEMPO tp = {sizeof tp, 0};
    CHECK(midiStreamProperty(s, (LPBYTE)&tp, MIDIPROP_GET | MIDIPROP_TEMPO) == 0 && tp.dwTempo == 500000, "midiStreamProperty get");
    static DWORD events[] = {
        0, 0, (MEVT_SHORTMSG << 24) | 0x643C90, 48, 0, MEVT_F_CALLBACK | (MEVT_SHORTMSG << 24) | 0x3C80, 48, 0, MEVT_NOP << 24,
    };
    memset(&x, 0, sizeof x);
    x.lpData = (LPSTR)events;
    x.dwBufferLength = x.dwBytesRecorded = sizeof events;
    CHECK(midiStreamOut(s, &x, sizeof x) == MIDIERR_UNPREPARED, "an unprepared stream buffer");
    CHECK(midiOutPrepareHeader((HMIDIOUT)s, &x, sizeof x) == 0 && midiStreamOut(s, &x, sizeof x) == 0, "midiStreamOut");
    DWORD start = GetTickCount();
    CHECK(midiStreamRestart(s) == 0, "midiStreamRestart");
    while (!(x.dwFlags & MHDR_DONE) && GetTickCount() - start < 3000)
        WaitForSingleObject(ev, 100);
    CHECK(x.dwFlags & MHDR_DONE, "the stream buffer never done");
    CHECK(GetTickCount() - start >= 400, "the stream played too fast");
    CHECK(x.dwOffset == 12, "MOM_POSITIONCB's offset");
    MMTIME t;
    memset(&t, 0, sizeof t);
    t.wType = TIME_TICKS;
    CHECK(midiStreamPosition(s, &t, sizeof t) == 0 && t.wType == TIME_TICKS && t.u.ticks <= 96, "midiStreamPosition");
    CHECK(midiOutUnprepareHeader((HMIDIOUT)s, &x, sizeof x) == 0 && midiStreamStop(s) == 0 && midiStreamClose(s) == 0,
          "midiStreamClose");
    CloseHandle(ev);
    /* the sequencer */
    char mid[MAX_PATH], cmd[MAX_PATH + 64], ret[64];
    beside(mid, "MMTEST.MID");
    FILE *f = fopen(mid, "wb");
    CHECK(f && fwrite(song, 1, sizeof song, f) == sizeof song, "MMTEST.MID written");
    fclose(f);
    snprintf(cmd, sizeof cmd, "open \"%s\" type sequencer alias tune", mid);
    CHECK(mciSendStringA(cmd, ret, sizeof ret, NULL) == 0, "open");
    CHECK(mciSendStringA("status tune length", ret, sizeof ret, NULL) == 0 && atoi(ret) >= 450 && atoi(ret) <= 550, "status length");
    CHECK(mciSendStringA("set tune time format milliseconds", NULL, 0, NULL) == 0, "set time format");
    CHECK(mciSendStringA("capability tune device type", ret, sizeof ret, NULL) == 0 && strcmp(ret, "sequencer") == 0, "capability");
    CHECK(mciSendStringA("play tune from 0 wait", NULL, 0, NULL) == 0, "play wait");
    CHECK(mciSendStringA("status tune mode", ret, sizeof ret, NULL) == 0 && strcmp(ret, "stopped") == 0, "stopped after play");
    CHECK(mciSendStringA("play tune from 0", NULL, 0, NULL) == 0 && mciSendStringA("status tune mode", ret, sizeof ret, NULL) == 0 &&
              strcmp(ret, "playing") == 0,
          "playing");
    CHECK(mciSendStringA("pause tune", NULL, 0, NULL) == 0 && mciSendStringA("status tune mode", ret, sizeof ret, NULL) == 0 &&
              strcmp(ret, "paused") == 0,
          "pause");
    MCIDEVICEID id = mciGetDeviceIDA("tune");
    CHECK(id, "mciGetDeviceIDA");
    MCI_SEEK_PARMS sk = {0, 0};
    CHECK(mciSendCommandA(id, MCI_SEEK, MCI_SEEK_TO_START, (DWORD_PTR)&sk) == 0, "MCI_SEEK");
    MCI_PLAY_PARMS pl = {0, 0, 0};
    CHECK(mciSendCommandA(id, MCI_PLAY, MCI_WAIT, (DWORD_PTR)&pl) == 0, "MCI_PLAY");
    MCI_STATUS_PARMS st = {0, 0, MCI_STATUS_POSITION, 0};
    CHECK(mciSendCommandA(id, MCI_STATUS, MCI_STATUS_ITEM, (DWORD_PTR)&st) == 0 && st.dwReturn >= 450, "the position at the end");
    CHECK(mciSendCommandA(id, MCI_CLOSE, 0, 0) == 0 && !mciGetDeviceIDA("tune"), "MCI_CLOSE");
    DeleteFileA(mid);
    return NULL;
}

static const struct wt_case cases[] = {
    CASE(timers), CASE(wave_out), CASE(wave_in), CASE(mmio), CASE(acm), CASE(mci_strings), CASE(midi_out),
};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    return wt_main("WINMM", cases, COUNT(cases));
}
