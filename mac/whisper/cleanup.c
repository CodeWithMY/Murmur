// The few parts of llama.cpp that Murmur uses to clean up text, behind plain functions. They're in the
// same library as Whisper's, because both share the code that talks to the graphics chip.
#include <ggml-backend.h>
#include <llama.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

// The functions that replace these are too new for older copies of llama.cpp.
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

void murmur_load_backends(const char *folder);

enum { context_size = 4096, batch_size = 1024 };
#ifndef longest_guess
#define longest_guess 12
#endif

typedef struct {
    struct llama_model *model;
    struct llama_context *context;
    const struct llama_vocab *vocab;
    struct llama_batch batch;
    /// How many tokens of the instructions are kept between texts.
    int kept;
    atomic_bool is_stopped;
} Cleanup;

static void ignore(enum ggml_log_level level, const char *text, void *data) {}

/// Adds the tokens of `text` to `tokens`. What was dictated is never read as a control token.
static int add(Cleanup *it, const char *text, bool is_ours, llama_token *tokens, int count) {
    int added = llama_tokenize(it->vocab, text, (int)strlen(text), tokens + count, context_size - count, false, is_ours);
    return added < 0 ? -1 : count + added;
}

/// Reads tokens into the context. The last `wanted` of them can be asked what comes next.
static bool read(Cleanup *it, const llama_token *tokens, int count, int position, int wanted) {
    for (int start = 0; start < count; start += batch_size) {
        int size = count - start < batch_size ? count - start : batch_size;
        it->batch.n_tokens = size;
        for (int i = 0; i < size; i++) {
            it->batch.token[i] = tokens[start + i];
            it->batch.pos[i] = position + start + i;
            it->batch.n_seq_id[i] = 1;
            it->batch.seq_id[i][0] = 0;
            it->batch.logits[i] = start + i >= count - wanted;
        }
        if (atomic_load(&it->is_stopped) || llama_decode(it->context, it->batch) != 0) return false;
    }
    return true;
}

/// The likeliest token after the one at `index` in the last batch.
static llama_token next(Cleanup *it, int index) {
    const float *scores = llama_get_logits_ith(it->context, index);
    int best = 0;
    for (int i = 1, count = llama_vocab_n_tokens(it->vocab); i < count; i++) if (scores[i] > scores[best]) best = i;
    return best;
}

void murmur_cleanup_close(void *cleanup) {
    Cleanup *it = cleanup;
    if (!it) return;
    if (it->context) {
        llama_batch_free(it->batch);
        llama_free(it->context);
    }
    if (it->model) llama_model_free(it->model);
    free(it);
}

/// Loads the model and reads the instructions that come before every text.
void *murmur_cleanup_open(const char *model, const char *backends, const char *instructions) {
    llama_log_set(ignore, NULL);
    murmur_load_backends(backends);
    Cleanup *it = calloc(1, sizeof *it);
    struct llama_model_params how = llama_model_default_params();
    how.n_gpu_layers = -1;
    it->model = llama_model_load_from_file(model, how);
    if (!it->model) return murmur_cleanup_close(it), NULL;
    it->vocab = llama_model_get_vocab(it->model);
    struct llama_context_params params = llama_context_default_params();
    params.n_ctx = context_size;
    params.n_batch = params.n_ubatch = batch_size;
    params.n_seq_max = 1;
    params.swa_full = true;  // So that it can go back to just after the instructions.
    params.no_perf = true;
    it->context = llama_init_from_model(it->model, params);
    if (!it->context) return murmur_cleanup_close(it), NULL;
    it->batch = llama_batch_init(batch_size, 0, 1);
    llama_token tokens[context_size];
    it->kept = add(it, instructions, true, tokens, 0);
    if (it->kept <= 0 || !read(it, tokens, it->kept, 0, 1)) return murmur_cleanup_close(it), NULL;
    return it;
}

/// Whether `murmur_cleanup_run` should give up soon. Can be called from any thread.
void murmur_cleanup_stop(void *cleanup, bool is_stopped) { atomic_store(&((Cleanup *)cleanup)->is_stopped, is_stopped); }

/// Writes the cleaned-up text to `result`. Returns false if that failed, was stopped or doesn't fit.
///
/// Most of the text stays as it was, so the next few words are guessed from it and then checked all
/// at once. That's several times faster, and gives exactly the same result.
bool murmur_cleanup_run(
    void *cleanup, const char *before, const char *text, const char *after, int limit, char *result, size_t capacity) {
    Cleanup *it = cleanup;
    llama_memory_t memory = llama_get_memory(it->context);
    if (!llama_memory_seq_rm(memory, 0, it->kept, -1)) return false;

    llama_token prompt[context_size];
    int first = add(it, before, false, prompt, 0);
    int last = first < 0 ? -1 : add(it, text, false, prompt, first);
    int count = last < 0 ? -1 : add(it, after, true, prompt, last);
    if (count <= 0 || it->kept + count + limit + longest_guess >= context_size) return false;
    if (!read(it, prompt, count, it->kept, 1)) return false;

    int position = it->kept + count, source = first, written = 0;
    size_t length = 0;
    llama_token previous = -1, token = next(it, -1);
    while (written < limit) {
        if (llama_vocab_is_eog(it->vocab, token)) {
            result[length] = 0;
            return true;
        }
        int size = llama_token_to_piece(it->vocab, token, result + length, (int)(capacity - length - 1), 0, false);
        if (size < 0 || length + size + 1 >= capacity) return false;
        length += size;
        written++;

        // Find where in the text this is: the next word, or a little further on if some were left out.
        bool is_found = source < last && prompt[source] == token;
        for (int i = source; !is_found && i < last && i < source + 60; i++) {
            if (prompt[i] == token && i > first && prompt[i - 1] == previous) source = i, is_found = true;
        }
        if (is_found) source++;
        previous = token;

        llama_token guess[1 + longest_guess] = {token};
        int guesses = 0;
        // After a word that was changed, carry on with the one after it.
        for (int i = is_found ? source : source + 1; i < last && guesses < longest_guess; i++) guess[++guesses] = prompt[i];
        if (!read(it, guess, guesses + 1, position, guesses + 1)) return false;
        position++;
        int right = 0;
        token = next(it, 0);
        while (right < guesses && token == guess[right + 1] && written < limit) {
            size = llama_token_to_piece(it->vocab, token, result + length, (int)(capacity - length - 1), 0, false);
            if (size < 0 || length + size + 1 >= capacity) return false;
            length += size;
            written++;
            previous = token;
            right++;
            token = next(it, right);
        }
        if (right > 0) source = (is_found ? source : source + 1) + right;
        position += right;
        if (right < guesses && !llama_memory_seq_rm(memory, 0, position, -1)) return false;
    }
    return false;
}
