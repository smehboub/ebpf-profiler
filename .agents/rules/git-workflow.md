---
description: Règles Git, branches et création de Pull Requests (sessions locales et remote agents)
trigger: always_on
---

# Règles Git & Pull Requests

- **Session locale** : ne jamais exécuter `git add`, `git commit`, `git push` ni créer/changer de branche sans demande explicite de l'utilisateur (pour lui permettre d'analyser les diffs).
- **Tâche Pull Request / session remote agent** :
  - Crée toujours une branche dédiée (`feat/...` ou `fix/...`) avant de modifier des fichiers.
  - Avant tout commit, configure l'identité Git locale avec :
    `git config user.name "smehboub"`
    `git config user.email "sophienmehboub@gmail.com"`
  - Utilise exclusivement les commandes CLI standard (`git add`, `git commit`, `git push`) et `gh pr create` authentifiée via la variable d'environnement `GH_TOKEN` (injectée dans les sessions remote). N'utilise jamais les outils MCP/API GitHub intégrés (afin d'éviter l'auteur `web-flow` et le badge d'application).
