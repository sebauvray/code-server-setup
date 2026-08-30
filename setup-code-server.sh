#!/bin/sh
# Post-install de code-server : durcir ce que l'installation laisse en
# clair. `brew install` (ou le .deb) ne fait que poser le binaire — au
# premier démarrage code-server écrit une config par défaut :
#
#   bind-addr: 127.0.0.1:8080
#   password: <aléatoire en clair>
#
# Ce que fait ce script : remplacer le mot de passe en clair par un hash
# argon2id, et garder code-server sur la loopback.
#
# Le bind reste 127.0.0.1 par défaut : code-server n'est alors joignable que
# depuis la machine, donc uniquement via le reverse proxy que l'on met devant
# (qui, lui, porte le TLS). Le forcer à 0.0.0.0 l'exposerait en clair sur
# toutes les interfaces, court-circuitant ce proxy — à ne faire qu'en
# connaissance de cause, via BIND_ADDR ci-dessous.
#
# Idempotent : rejouable sans rien casser. Un hashed-password déjà présent
# est CONSERVÉ (ré-installer ne doit pas invalider le mot de passe connu de
# l'utilisateur) — seul un premier passage en génère un.
#
# Sortie stdout = un rapport destiné à être lu (c'est le seul moment où un
# mot de passe fraîchement généré est lisible en clair). Tout le bruit des
# commandes part donc dans /dev/null.

set -eu

# Lancé par un LaunchAgent / une unit systemd, ce script hérite d'un PATH
# réduit à /usr/bin:/bin:/usr/sbin:/sbin — sans ça, ni brew, ni code-server,
# ni argon2 ne sont trouvables. Les deux préfixes couvrent Apple Silicon et
# Intel.
PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
export PATH

# Surchargeables par l'environnement : les valeurs par défaut sont celles
# d'une machine derrière un reverse proxy, qui est le cas d'usage visé.
CONFIG_DIR="${CONFIG_DIR:-$HOME/.config/code-server}"
CONFIG="$CONFIG_DIR/config.yaml"
BIND_ADDR="${BIND_ADDR:-127.0.0.1:8080}"
# Extension installée au passage. Vide = n'en installer aucune.
EXTENSION="${EXTENSION-anthropic.claude-code}"

mkdir -p "$CONFIG_DIR"

# --- Mot de passe -----------------------------------------------------
# Un hash déjà en place est réutilisé tel quel; sinon on en fabrique un et
# c'est la seule fois où le mot de passe en clair existe.
existing_hash=""
if [ -f "$CONFIG" ]; then
	existing_hash=$(sed -n 's/^hashed-password:[[:space:]]*//p' "$CONFIG" | tr -d '"' | head -n 1)
fi

generated_password=""
if [ -n "$existing_hash" ]; then
	hash="$existing_hash"
else
	# argon2 est la seule dépendance ajoutée; code-server n'accepte que ce
	# format pour hashed-password. Install via le package manager de l'OS
	# (brew sur macOS, apt sur Debian/Ubuntu).
	if ! command -v argon2 >/dev/null 2>&1; then
		if command -v brew >/dev/null 2>&1; then
			brew install argon2 >/dev/null 2>&1 || true
		elif command -v apt-get >/dev/null 2>&1; then
			sudo DEBIAN_FRONTEND=noninteractive apt-get install -y argon2 >/dev/null 2>&1 || true
		fi
	fi
	command -v argon2 >/dev/null 2>&1 || {
		echo "✗ Impossible d'installer argon2 (requis pour hacher le mot de passe)."
		exit 1
	}
	generated_password=$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 28)
	salt=$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 16)
	hash=$(printf '%s' "$generated_password" | argon2 "$salt" -id -t 3 -m 16 -p 4 -e)
fi

# --- Config -----------------------------------------------------------
# Réécriture complète plutôt que du sed en place : le fichier n'a que
# quelques clés et on veut garantir l'état final (notamment l'absence de la
# clé `password:` en clair, que code-server préfère à hashed-password).
umask 077
cat >"$CONFIG" <<EOF
# Généré par setup-code-server.sh — rejouable, toute édition sera écrasée.
bind-addr: $BIND_ADDR
auth: password
hashed-password: "$hash"
# TLS terminé par le reverse proxy placé devant, pas par code-server.
cert: false
EOF
chmod 600 "$CONFIG"

# --- Redémarrage ------------------------------------------------------
# Le service tourne encore avec la config qu'on vient de remplacer : il faut
# le relancer pour qu'il la relise. brew (LaunchAgent) sur macOS, unit
# systemd template sur Linux.
if command -v brew >/dev/null 2>&1; then
	brew services restart code-server >/dev/null 2>&1 || true
else
	sudo systemctl restart "code-server@$USER" >/dev/null 2>&1 || true
fi

# --- Extension --------------------------------------------------------
# --config est passé explicitement : sans lui, le CLI de code-server crée un
# répertoire littéral « ~ » dans le cwd courant au lieu d'écrire dans $HOME.
extension_status="aucune demandée"
if [ -n "$EXTENSION" ]; then
	extension_status="déjà présente"
fi
if [ -n "$EXTENSION" ] && ! code-server --config "$CONFIG" --list-extensions 2>/dev/null | grep -qi "^$EXTENSION$"; then
	if code-server --config "$CONFIG" --install-extension "$EXTENSION" >/dev/null 2>&1; then
		extension_status="installée"
	else
		extension_status="échec (à installer à la main)"
	fi
fi

# --- Rapport ----------------------------------------------------------
echo "Extension ${EXTENSION:-(aucune)} : $extension_status"
echo "Écoute : $BIND_ADDR (joignable par le reverse proxy)"
echo ""
if [ -n "$generated_password" ]; then
	echo "Mot de passe (affiché une seule fois — note-le maintenant) :"
	echo ""
	echo "    $generated_password"
	echo ""
	echo "Il est stocké haché (argon2id) dans $CONFIG."
else
	echo "Mot de passe : inchangé (hash déjà présent dans $CONFIG)."
fi
