# code-server-setup

Durcit une installation fraîche de [code-server](https://github.com/coder/code-server)
et la rend exploitable derrière un reverse proxy.

`brew install code-server` (ou le `.deb`) ne fait que poser le binaire. Au
premier démarrage, code-server écrit une config par défaut avec un **mot de
passe en clair** dans `~/.config/code-server/config.yaml`. Ce script le
remplace par un hash argon2id, fixe le bind et redémarre le service.

## Utilisation

```sh
./setup-code-server.sh
```

Le script est **idempotent** : rejouable sans rien casser. Un
`hashed-password` déjà présent est conservé — seul un premier passage génère
un mot de passe, affiché **une seule fois** sur stdout.

Ce qu'il fait :

1. génère un mot de passe, le hache en argon2id (installe `argon2` via brew
   ou apt si besoin) ;
2. réécrit `config.yaml` : `bind-addr`, `auth: password`, le hash, et
   `cert: false` (le TLS est porté par le proxy devant) ;
3. redémarre le service (`brew services` ou `systemctl`) pour qu'il relise
   la config ;
4. installe une extension, si demandée ;
5. imprime un rapport.

### Variables

| Variable | Défaut | Rôle |
|---|---|---|
| `BIND_ADDR` | `127.0.0.1:8080` | Adresse d'écoute. |
| `EXTENSION` | `anthropic.claude-code` | Extension à installer. Vide = aucune. |
| `CONFIG_DIR` | `~/.config/code-server` | Où vit `config.yaml`. |

**Sur `BIND_ADDR`** : le défaut loopback est un choix de sécurité.
code-server n'est alors joignable que depuis la machine, donc uniquement par
le reverse proxy qu'on met devant — lui seul est exposé, et il porte le TLS.
Passer `0.0.0.0` expose code-server en clair sur toutes les interfaces et
court-circuite ce proxy.

## Prérequis

- `code-server` installé et démarré une première fois ;
- `brew` (macOS) ou `apt-get` (Debian/Ubuntu) pour installer `argon2`, si
  absent ;
- un reverse proxy devant, si l'accès distant est voulu.

## Avec FlowHub

Le workflow `vscode` référence ce dépôt et joue le script en post-install :

```yaml
sources:
  setup:
    url: "https://github.com/sebauvray/code-server-setup.git"

post_install:
  - run.script:
      script: "${sources.setup}/setup-code-server.sh"
```

Le dépôt reste utilisable seul : FlowHub ne fait que le cloner et lancer le
script.
