#!/bin/sh
# Ajoute des indexeurs à la Prowlarr de dev (une seule fois : ne fait rien s'il en existe déjà).
#   PROWLARR_URL / PROWLARR_API_KEY : instance à configurer
#   INDEXERS : noms de définitions Prowlarr séparés par des espaces (ex. « c411 yts »)
#   APIKEY_<NOM> : clé API d'un indexeur privé (ex. APIKEY_C411), écrite dans son champ « apikey »
set -eu

apk add --no-cache curl jq >/dev/null

api() { curl -fsS -H "X-Api-Key: $PROWLARR_API_KEY" -H "Content-Type: application/json" "$@"; }

echo "Attente de Prowlarr ($PROWLARR_URL)…"
i=0
until api "$PROWLARR_URL/api/v1/system/status" >/dev/null 2>&1; do
  i=$((i + 1))
  [ "$i" -ge 90 ] && { echo "Prowlarr ne répond pas." >&2; exit 1; }
  sleep 2
done

if [ "$(api "$PROWLARR_URL/api/v1/indexer" | jq 'length')" -gt 0 ]; then
  echo "Des indexeurs existent déjà : rien à faire."
  exit 0
fi

schema=$(mktemp)
api "$PROWLARR_URL/api/v1/indexer/schema" > "$schema"

for name in $INDEXERS; do
  key_var="APIKEY_$(echo "$name" | tr 'a-z-' 'A-Z_')"
  key=$(eval "printf '%s' \"\${$key_var:-}\"")
  body=$(jq --arg n "$name" --arg key "$key" '
    [.[] | select((.definitionName // "" | ascii_downcase) == ($n | ascii_downcase))][0]
    | if . == null then empty else
        .enable = true | .appProfileId = 1 | .name = (.name // $n)
        | if $key != "" then .fields |= map(if (.name | ascii_downcase | endswith("apikey")) then .value = $key else . end) else . end
      end' "$schema")
  if [ -z "$key" ] && echo "$body" | jq -e '.privacy == "private"' >/dev/null 2>&1; then
    echo "Attention : $name est privé et $key_var est vide (indexeur ajouté sans clé)." >&2
  fi
  if [ -z "$body" ]; then
    echo "Définition inconnue : $name (voir les noms dans Prowlarr → Indexers → Add)." >&2
    continue
  fi
  # forceSave : enregistre même si le test de l'indexeur échoue (site temporairement injoignable).
  if echo "$body" | api -X POST "$PROWLARR_URL/api/v1/indexer?forceSave=true" -d @- >/dev/null; then
    echo "Indexeur ajouté : $name"
  else
    echo "Échec de l'ajout : $name" >&2
  fi
done
