# Live statistics: how to use it

- `./onylith server qwen4 --dashboard`, then open `http://127.0.0.1:8080/stats`. For another port: `./onylith server qwen4 8090 --dashboard`.
- Directly: `bin/engine serve --model DIR --stats on`. Default is `off`; then there is no page, no `/metrics`, and nothing is counted.
- `/stats` is the page, `/stats/data` its figures (JSON), `/metrics` the same figures for Prometheus (example: `prometheus.yml`).
- Only programs on this Mac can reach it, unless the server was started with `--network`: then other computers can open the page too, but the figures need the key. With `ENGINE_KEY` set, the figures always need that key. There is no text of conversations in it, only numbers and the model's name.
- The page speaks Dutch, English, French and Italian: it follows the browser, remembers your choice, and `/stats?lang=fr` sets it.
- See every state of the page without a model: open `src/stats.html#demo=writing` (reading, thinking, rest, dense, mistral, empty, gone, key).

Useful queries:

    # writing speed while writing
    rate(onylith_written_tokens_total[1m]) / (rate(onylith_write_seconds_total[1m]) > 0)
    # reading speed
    rate(onylith_prompt_tokens_total{source="computed"}[5m]) / ignoring(source) (rate(onylith_read_seconds_total[5m]) > 0)
    # share of the writing time spent waiting for the SSD
    rate(onylith_ssd_wait_seconds_total{phase="write"}[1m]) / ignoring(phase) (rate(onylith_write_seconds_total[1m]) > 0)
    # guesses that were right
    rate(onylith_guessed_tokens_accepted_total[5m]) / rate(onylith_guessed_tokens_total[5m])
    # 95% of the answers began within
    histogram_quantile(0.95, rate(onylith_time_to_first_token_seconds_bucket[1h]))
    # with the model's name beside it
    rate(onylith_written_tokens_total[1m]) * on (instance, job) group_left (model) onylith_model_info

These queries were not tried on a Prometheus server.
