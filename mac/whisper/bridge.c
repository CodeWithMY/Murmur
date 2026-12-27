// The few parts of whisper.cpp that Murmur uses, behind plain functions. Murmur loads this while
// it's running, so it still works, with Apple's speech engine, where Whisper can't be used.
#include <ggml-backend.h>
#include <stdbool.h>
#include <string.h>
#include <whisper.h>

static void ignore(enum ggml_log_level level, const char *text, void *data) {}

void *murmur_whisper_open(const char *model, const char *backends) {
    static bool is_ready = false;
    if (!is_ready) {
        // Its messages can include what was said.
        whisper_log_set(ignore, NULL);
        ggml_log_set(ignore, NULL);
        ggml_backend_load_all_from_path(backends);
        is_ready = true;
    }
    struct whisper_context_params params = whisper_context_default_params();
    params.use_gpu = true;
    params.flash_attn = true;
    return whisper_init_from_file_with_params(model, params);
}

/// The text of a token, or NULL after the last one that stands for text.
const char *murmur_whisper_token(void *context, int id) {
    return id < whisper_token_eot(context) ? whisper_token_to_str(context, id) : NULL;
}

/// Writes what was said to `text`. Returns false if that failed or it doesn't fit.
bool murmur_whisper_run(
    void *context, const float *samples, int count, const int *prompt, int prompt_count, char *text,
    size_t capacity) {
    struct whisper_full_params params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.language = "en";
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
