#!/bin/bash
# ローカル計測付きベンチ: ログ/統計リセット → ベンチ実行 → alp / pg_stat_statements / docker stats を集計
#   使い方: tools/bench.sh [ベンチへの追加引数...]
#   結果: tools/logs/<日時>/ に保存し、要約を表示する
set -u
cd "$(dirname "$0")/.."
ROOT=$PWD
ALP=${ALP:-$HOME/.local/bin/alp}
OUT=tools/logs/$(date +%m%d-%H%M%S)
mkdir -p "$OUT"
APPS=(asia europe america)
DB=isureal-dev-db-asia-1
psql_db() { docker exec "$DB" psql -U isureal -d isureal -X -P pager=off "$@"; }

# ---- 前処理 ----
for r in "${APPS[@]}"; do
  docker exec "isureal-dev-app-$r-1" sh -c ': > /var/log/nginx/access.ltsv' || echo "WARN: $r のログを空にできません"
done
psql_db -qAtc "CREATE EXTENSION IF NOT EXISTS pg_stat_statements; SELECT pg_stat_statements_reset(); SELECT pg_stat_reset();" >/dev/null \
  || echo "WARN: pg_stat_statements をリセットできません"

# ---- ベンチ中のリソース使用量を記録 ----
( while :; do
    docker stats --no-stream --format '{{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}' >> "$OUT/docker-stats.tsv"
  done ) &
STATS_PID=$!

# ---- ベンチ実行（ホストに Go が無いので golang コンテナで）----
docker run --rm --network host \
  -v "$ROOT":/src -v isureal-gomod:/go/pkg/mod -v isureal-gocache:/root/.cache/go-build \
  -w /src/bench golang:1.26 go run . "$@" > "$OUT/result.json" 2> "$OUT/progress.log"
kill "$STATS_PID" 2>/dev/null; wait "$STATS_PID" 2>/dev/null

# ---- alp ----
for r in "${APPS[@]}"; do
  docker exec "isureal-dev-app-$r-1" cat /var/log/nginx/access.ltsv > "$OUT/$r.ltsv"
done
cat "$OUT"/{asia,europe,america}.ltsv > "$OUT/all.ltsv"
MATCH='^/api/users/[^/]+$,^/api/posts/[^/]+/comments$,^/api/posts/[^/]+/realmojis$,^/api/posts/[^/]+$,^/api/memories/.+,^/api/comments/.+,^/api/realmojis/.+,^/api/images/.+,^/api/friend-requests/[^/]+/[^/]+,^/api/friendships/.+,^/api/follows/.+,^/api/blocks/.+,^/api/admin/users/.+/certification'
for f in all asia europe america; do
  "$ALP" ltsv --file "$OUT/$f.ltsv" -m "$MATCH" --sort sum -r \
    -o count,method,uri,min,avg,p99,max,sum,2xx,4xx,5xx > "$OUT/alp-$f.txt"
done

# ---- pg_stat_statements ----
psql_db -c "
SELECT calls, round(total_exec_time::numeric) AS total_ms, round(mean_exec_time::numeric, 2) AS mean_ms, rows,
       left(regexp_replace(query, '\s+', ' ', 'g'), 180) AS query
FROM pg_stat_statements WHERE dbid = (SELECT oid FROM pg_database WHERE datname = 'isureal')
ORDER BY total_exec_time DESC LIMIT 40" > "$OUT/pgss.txt"

# ---- テーブルごとの全件走査（インデックス不足の発見用）----
psql_db -c "
SELECT relname, seq_scan, seq_tup_read, idx_scan, n_live_tup FROM pg_stat_user_tables
WHERE seq_tup_read > 0 ORDER BY seq_tup_read DESC LIMIT 15" > "$OUT/seqscan.txt"

# ---- docker stats の要約（コンテナごとの平均/最大 CPU%）----
awk -F'\t' '{gsub("%","",$2); $2+=0; n[$1]++; s[$1]+=$2; if($2>m[$1])m[$1]=$2}
  END{printf "%-32s %8s %8s\n","container","avgCPU%","maxCPU%"; for(k in n) printf "%-32s %8.1f %8.1f\n",k,s[k]/n[k],m[k]}' \
  "$OUT/docker-stats.tsv" | sort > "$OUT/docker-stats-summary.txt"

# ---- 要約表示 ----
echo "===== 結果 ($OUT) ====="
if command -v jq >/dev/null; then
  jq -r '"pass=\(.pass) score=\(.score)\nreason=\(.reason // "")", "story:", (.story[]? | "  " + .)' "$OUT/result.json"
else
  head -c 600 "$OUT/result.json"; echo
fi
echo; echo "===== alp (all, 上位) ====="; head -25 "$OUT/alp-all.txt"
echo; echo "===== pg_stat_statements (上位) ====="; head -17 "$OUT/pgss.txt"
echo; echo "===== 全件走査 (上位) ====="; head -10 "$OUT/seqscan.txt"
echo; echo "===== CPU ====="; cat "$OUT/docker-stats-summary.txt"
