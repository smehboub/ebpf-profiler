---
description: Protocole de test de bout en bout pour les charts Helm et manifests Kubernetes (Kind avec repli sur KWOK et conteneurs Docker isolés)
trigger: model_decision
---

Lorsqu'une tâche modifie ou demande de tester des charts Helm ou des manifests Kubernetes, teste de bout en bout dans un cluster Kind. Si Kind est bloqué par la sandbox (ex. restriction noyau sur `kubelet`), applique ce plan B :

1. Lance un cluster `kwok` pour valider `helm upgrade -i`, les CRDs et (si un opérateur est impliqué) exécute le conteneur de l'opérateur pointé sur le kubeconfig `kwok` pour vérifier la réconciliation sans erreur.
2. Teste les binaires et les configs extraites des manifests dans des conteneurs Docker isolés (reliés sur un réseau Docker avec les alias DNS Kubernetes attendus si plusieurs composants communiquent entre eux).

Nettoie systématiquement uniquement les clusters, conteneurs, réseaux et fichiers temporaires créés pour les tests (ne supprime jamais un cluster préexistant).
