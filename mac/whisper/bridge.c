// The few parts of whisper.cpp that Murmur uses, behind plain functions. Murmur loads this while
// it's running, so it still works, with Apple's speech engine, where Whisper can't be used.
#include <ggml-backend.h>
#include <pthread.h>
#include <stdbool.h>
#include <string.h>
#include <whisper.h>

static void ignore(enum ggml_log_level level, const char *text, void *data) {}

/// Loads the code for the graphics chip, once for both Whisper and the cleanup model.
void murmur_load_backends(const char *folder) {
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    static bool is_ready = false;
    pthread_mutex_lock(&lock);
    if (!is_ready) {
        // Its messages can include what was said.
        ggml_log_set(ignore, NULL);
        ggml_backend_load_all_from_path(folder);
        is_ready = true;
    }
    pthread_mutex_unlock(&lock);
}

void *murmur_whisper_open(const char *model, const char *backends) {
    whisper_log_set(ignore, NULL);
    murmur_load_backends(backends);
    struct whisper_context_params params = whisper_context_default_params();
    params.use_gpu = true;
    params.flash_attn = true;
    return whisper_init_from_file_with_params(model, params);
}

/// The text of a token, or NULL after the last one that stands for text.
const char *murmur_whisper_token(void *context, int id) {
    return id < whisper_token_eot(context) ? whisper_token_to_str(context, id) : NULL;
}

/// How likely it is that this is English, and that it's Hindi. Whisper often takes Hindi for Urdu, which
/// sounds the same.
bool murmur_whisper_detect(void *context, const float *samples, int count, float *english, float *hindi) {
    float likely[256];
    if (whisper_lang_max_id() >= 256 || whisper_pcm_to_mel(context, samples, count, 4) != 0) return false;
    if (whisper_lang_auto_detect(context, 0, 4, likely) < 0) return false;
    *english = likely[whisper_lang_id("en")];
    *hindi = likely[whisper_lang_id("hi")] + likely[whisper_lang_id("ur")];
    return true;
}

/// Writes what was said to `text`. Returns false if that failed or it doesn't fit.
bool murmur_whisper_run(
    void *context, const float *samples, int count, const char *language, const int *prompt, int prompt_count,
    char *text, size_t capacity) {
    struct whisper_full_params params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.language = language;
    params.prompt_tokens = prompt;
    params.prompt_n_tokens = prompt_count;
    params.no_context = true;
    params.no_timestamps = true;
    params.suppress_nst = true;
    params.print_progress = false;
    params.print_timestamps = false;
    if (whisper_full(context, params, samples, count) != 0) return false;
    text[0] = 0;
    for (int i = 0; i < whisper_full_n_segments(context); i++) {
        if (strlcat(text, whisper_full_get_segment_text(context, i), capacity) >= capacity) return false;
    }
    return true;
}

void murmur_whisper_close(void *context) { whisper_free(context); }
