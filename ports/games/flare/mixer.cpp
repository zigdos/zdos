#include <SDL_mixer.h>
#include <algorithm>
#include <cstdio>
#include <vector>
#include <vorbis/vorbisfile.h>

struct Mix_Chunk {
	std::vector<Sint16> samples; // left and right in turn
};

struct Mix_Music {
	OggVorbis_File file;
	SDL_AudioStream *stream; // to the format of the device
	int channels, rate, section;
	bool ended;
};

struct Channel {
	Mix_Chunk *chunk; // NULL: free
	size_t at;
	int loops;
	int volume, distance;
	bool paused, ended;
};

static SDL_AudioDeviceID device;
static SDL_AudioSpec spec;
static std::vector<Channel> channels;
static size_t next_channel;
static void (*on_finished)(int);
static int music_volume = MIX_MAX_VOLUME, music_loops;
static Mix_Music *playing;
static bool music_paused;

struct Lock {
	Lock() { if (device) SDL_LockAudioDevice(device); }
	~Lock() { if (device) SDL_UnlockAudioDevice(device); }
};

// READING

static bool openVorbis(OggVorbis_File *file, const char *name) {
	FILE *f = fopen(name, "rb");
	if (!f) {
		SDL_SetError("Couldn't open %s", name);
		return false;
	}
	if (ov_open_callbacks(f, file, NULL, 0, OV_CALLBACKS_DEFAULT) < 0) {
		SDL_SetError("Not an Ogg Vorbis file");
		fclose(f);
		return false;
	}
	return true;
}

// The next piece of a file, into its stream; false at the end
static bool decode(Mix_Music *m) {
	char part[8192];
	long n;
	do n = ov_read(&m->file, part, sizeof(part), 0, 2, 1, &m->section);
	while (n == OV_HOLE);
	if (n <= 0)
		return false;
	// The next song in a file may have another format:
	vorbis_info *info = ov_info(&m->file, -1);
	if (!m->stream || info->channels != m->channels || info->rate != m->rate) {
		SDL_AudioStream *s = SDL_NewAudioStream(AUDIO_S16SYS, info->channels, info->rate, AUDIO_S16SYS, 2, spec.freq);
		if (!s)
			return false;
		if (m->stream)
			SDL_FreeAudioStream(m->stream);
		m->stream = s;
		m->channels = info->channels;
		m->rate = info->rate;
	}
	return SDL_AudioStreamPut(m->stream, part, n) == 0;
}

Mix_Music *Mix_LoadMUS(const char *file) {
	Mix_Music *m = new Mix_Music();
	if (openVorbis(&m->file, file))
		return m;
	delete m;
	return NULL;
}

void Mix_FreeMusic(Mix_Music *m) {
	if (!m)
		return;
	{
		Lock lock;
		if (playing == m)
			playing = NULL;
	}
	if (m->stream)
		SDL_FreeAudioStream(m->stream);
	ov_clear(&m->file);
	delete m;
}

Mix_Chunk *Mix_LoadWAV(const char *file) {
	if (!device) {
		SDL_SetError("No sound device");
		return NULL;
	}
	Mix_Music *m = Mix_LoadMUS(file);
	if (!m)
		return NULL;
	while (decode(m)) {}
	Mix_Chunk *chunk = NULL;
	if (m->stream) {
		SDL_AudioStreamFlush(m->stream);
		chunk = new Mix_Chunk;
		chunk->samples.resize(SDL_AudioStreamAvailable(m->stream) / 4 * 2);
		int n = SDL_AudioStreamGet(m->stream, chunk->samples.data(), chunk->samples.size() * 2);
		chunk->samples.resize(std::max(n, 0) / 4 * 2);
	}
	Mix_FreeMusic(m);
	if (!chunk || chunk->samples.empty()) {
		delete chunk;
		SDL_SetError("No sound in %s", file);
		return NULL;
	}
	return chunk;
}

void Mix_FreeChunk(Mix_Chunk *chunk) {
	{
		Lock lock;
		for (Channel &c : channels)
			if (c.chunk == chunk)
				c.chunk = NULL;
	}
	delete chunk;
}

// MIXING

static void mixMusic(int *sum, int count) {
	Mix_Music *m = playing;
	if (!m || music_paused)
		return;
	Sint16 part[1024];
	bool rewound = false;
	while (count > 0) {
		int n = 0;
		if (m->stream)
			n = SDL_AudioStreamGet(m->stream, part, std::min<int>(count * 2, sizeof(part))) / 2;
		if (n > 0) {
			for (int i = 0; i < n; i++)
				sum[i] += part[i] * music_volume / MIX_MAX_VOLUME;
			sum += n;
			count -= n;
			rewound = false;
		} else if (n < 0 || m->ended) {
			playing = NULL;
			return;
		} else if (!decode(m)) {
			if (music_loops != 0 && !rewound && ov_pcm_seek(&m->file, 0) == 0) {
				if (music_loops > 0)
					music_loops--;
				rewound = true;
			} else {
				m->ended = true;
				if (m->stream)
					SDL_AudioStreamFlush(m->stream);
			}
		}
	}
}

static void mixChannel(Channel &c, int *sum, int count) {
	if (!c.chunk || c.paused || c.ended)
		return;
	const std::vector<Sint16> &from = c.chunk->samples;
	int volume = c.volume * (255 - c.distance) / 255;
	while (count > 0) {
		int n = std::min<size_t>(count, from.size() - c.at);
		if (volume > 0)
			for (int i = 0; i < n; i++)
				sum[i] += from[c.at + i] * volume / MIX_MAX_VOLUME;
		sum += n;
		count -= n;
		c.at += n;
		if (c.at < from.size())
			continue;
		if (c.loops == 0) {
			c.ended = true;
			return;
		}
		if (c.loops > 0)
			c.loops--;
		c.at = 0;
	}
}

static void SDLCALL mix(void *, Uint8 *to, int len) {
	Sint16 *out = reinterpret_cast<Sint16 *>(to);
	int left = len / 2, sum[2048];
	while (left > 0) {
		int count = std::min(left, 2048);
		std::fill_n(sum, count, 0);
		mixMusic(sum, count);
		for (Channel &c : channels)
			mixChannel(c, sum, count);
		for (int i = 0; i < count; i++)
			*out++ = std::min(std::max(sum[i], -32768), 32767);
		left -= count;
	}
}

int Mix_OpenAudio(int rate, Uint16, int, int samples) {
	if (SDL_InitSubSystem(SDL_INIT_AUDIO))
		return -1;
	SDL_AudioSpec want = {};
	want.freq = rate;
	want.format = AUDIO_S16SYS;
	want.channels = 2;
	want.samples = samples;
	want.callback = mix;
	device = SDL_OpenAudioDevice(NULL, 0, &want, &spec, 0);
	if (!device)
		return -1;
	SDL_PauseAudioDevice(device, 0);
	return 0;
}

void Mix_CloseAudio() {
	if (!device)
		return;
	SDL_CloseAudioDevice(device);
	device = 0;
	playing = NULL;
	channels.clear();
	SDL_QuitSubSystem(SDL_INIT_AUDIO);
}

// CHANNELS

static Channel *get(int channel) {
	return channel >= 0 && size_t(channel) < channels.size() ? &channels[channel] : NULL;
}

int Mix_AllocateChannels(int count) {
	Lock lock;
	Channel empty = {};
	empty.volume = MIX_MAX_VOLUME;
	channels.resize(count, empty);
	return count;
}

void Mix_ChannelFinished(void (*finished)(int)) { on_finished = finished; }

static void finish(int channel) {
	{
		Lock lock;
		channels[channel].chunk = NULL;
	}
	if (on_finished)
		on_finished(channel);
}

void Mix_Update() {
	for (size_t i = 0; i < channels.size(); i++) {
		bool ended;
		{
			Lock lock;
			ended = channels[i].chunk && channels[i].ended;
		}
		if (ended)
			finish(i);
	}
}

int Mix_PlayChannel(int channel, Mix_Chunk *chunk, int loops) {
	if (!device || !chunk)
		return -1;
	Lock lock;
	// In turn, as the game still keeps a list of the ones just ended:
	for (size_t i = 0; channel < 0 && i < channels.size(); i++) {
		size_t c = (next_channel + i) % channels.size();
		if (!channels[c].chunk)
			channel = c;
	}
	Channel *c = get(channel);
	if (!c)
		return -1;
	next_channel = channel + 1;
	c->chunk = chunk;
	c->at = 0;
	c->loops = loops;
	c->distance = 0;
	c->paused = c->ended = false;
	return channel;
}

int Mix_HaltChannel(int channel) {
	for (size_t i = 0; i < channels.size(); i++)
		if ((channel < 0 || i == size_t(channel)) && channels[i].chunk)
			finish(i);
	return 0;
}

static void setPaused(int channel, bool paused) {
	Lock lock;
	for (size_t i = 0; i < channels.size(); i++)
		if (channel < 0 || i == size_t(channel))
			channels[i].paused = paused;
}

void Mix_Pause(int channel) { setPaused(channel, true); }
void Mix_Resume(int channel) { setPaused(channel, false); }

static int clamped(int volume) { return std::min(std::max(volume, 0), MIX_MAX_VOLUME); }

int Mix_Volume(int channel, int volume) {
	Lock lock;
	for (size_t i = 0; i < channels.size(); i++)
		if (channel < 0 || i == size_t(channel))
			channels[i].volume = clamped(volume);
	return volume;
}

int Mix_SetPosition(int channel, Sint16, Uint8 distance) {
	Lock lock;
	Channel *c = get(channel);
	if (c)
		c->distance = distance;
	return c != NULL;
}

// MUSIC

int Mix_PlayMusic(Mix_Music *m, int loops) {
	if (!device || !m)
		return -1;
	Lock lock;
	ov_pcm_seek(&m->file, 0);
	if (m->stream)
		SDL_AudioStreamClear(m->stream);
	m->ended = false;
	music_loops = loops;
	music_paused = false;
	playing = m;
	return 0;
}

int Mix_HaltMusic() {
	Lock lock;
	playing = NULL;
	return 0;
}

void Mix_PauseMusic() { music_paused = true; }
void Mix_ResumeMusic() { music_paused = false; }

int Mix_VolumeMusic(int volume) {
	int old = music_volume;
	if (volume >= 0)
		music_volume = clamped(volume);
	return old;
}

int Mix_PlayingMusic() { return playing != NULL; }
