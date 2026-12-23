#!/usr/bin/env bash
# Prépare l'adresse de la base pour les étapes suivantes, sans jamais l'afficher.
set -euo pipefail
test -n "${SUPABASE_DB_URL:-}" || { echo "::error::Secret SUPABASE_DB_URL manquant"; exit 1; }
# Une adresse copiée depuis un téléphone peut contenir des retours à la ligne et perdre un tiret
SUPABASE_DB_URL=$(printf %s "$SUPABASE_DB_URL" | tr -d '[:space:]' | sed 's|@aws-1-eu-west1\.|@aws-1-eu-west-1.|')
echo "::add-mask::$SUPABASE_DB_URL"
echo "SUPABASE_DB_URL=$SUPABASE_DB_URL" >> "$GITHUB_ENV"
psql "$SUPABASE_DB_URL" -qAt -c "select 'Connexion à la base : ok'"
