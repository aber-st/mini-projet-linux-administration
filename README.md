# Administration Linux d’une promotion

**Abir Stitou** · Monôme · Mini-projet de fin de module Linux

[Rapport de quatre pages](docs/rapport.pdf) · [Captures originales](docs/captures/) · [Procédure de test](tests/PROCEDURE.md)

À partir de la liste fournie par la scolarité, le projet crée un compte par étudiant, prépare un espace collaboratif par classe et sauvegarde les données chaque nuit. Les exemples utilisent des identités fictives.

| Fichier | Rôle |
| --- | --- |
| [creer_comptes.sh](creer_comptes.sh) | Parties A et B, comptes, mots de passe et partages |
| [sauvegarde_homes.sh](sauvegarde_homes.sh) | Partie C, archive vérifiée et rotation |
| [supprimer_comptes.sh](supprimer_comptes.sh) | Bonus et nettoyage après archivage individuel |
| [etudiants.csv](etudiants.csv) | Jeu principal, avec une ligne vide, un doublon et un compte témoin |
| [tests/etudiants_erreurs.csv](tests/etudiants_erreurs.csv) | Six lignes incorrectes puis une ligne valide |
| [tests/verifier.sh](tests/verifier.sh) | Contrôles de la VM après import |
| [Guide de test](tests/PROCEDURE.md) | Commandes, résultats attendus et explications |

## Résultats observés

Essais réalisés sous Ubuntu 24.04.4 LTS dans une session temporaire VirtualBox, après instantané. Les comptes et la crontab de cette session ne persistent pas après son arrêt.

| Test | Observation |
| --- | --- |
| [Simulation](docs/captures/01-simulation.png) et [import](docs/captures/03-import.png) | 6 créations, 2 lignes ignorées, 0 erreur |
| [Relance](docs/captures/04-relance.png) | 0 création et 8 lignes ignorées |
| [Erreurs](docs/captures/02-erreurs.png) et [CSV Windows](docs/captures/11-csv.png) | Codes 1, 2 et 3 vérifiés. Dernière ligne sans retour traitée |
| [Partage](docs/captures/05-partage.png) | Écriture par deux membres de gi1, accès refusé à gi2 |
| [Rotation](docs/captures/06-rotation.png) et [cron](docs/captures/07-cron.png) | 7 archives, déclenchement à la minute puis planification à 02 h. Les 12 contrôles ont réussi |
| [Analyse statique](docs/captures/08-shellcheck.png) | Bash et ShellCheck 0.9.0, code 0 sur les quatre scripts |
| [Retrait](docs/captures/10-nettoyage.png) | 6 archives individuelles lisibles. Le témoin a été conservé |

## Démarrage sur une VM Ubuntu dédiée

Prendre un instantané **avant les tests**. Dans le terminal de la VM, ouvrir le dossier du dépôt. Installer les outils manquants et vérifier les scripts.

~~~
sudo apt update
sudo apt install -y acl openssl cron shellcheck util-linux
chmod +x ./*.sh tests/*.sh
for f in ./*.sh tests/*.sh; do bash -n "$f" || break; done
shellcheck ./*.sh tests/*.sh
./creer_comptes.sh -h
~~~

Le fichier `etudiants.csv` suppose que `temoin01` existe déjà et que les six autres logins sont libres. Créer le témoin uniquement sur une VM de test où ce nom est disponible. Il reste en dehors du registre du projet.

~~~
id temoin01 || sudo useradd -m -s /bin/bash temoin01
sudo ./creer_comptes.sh -n etudiants.csv
~~~

Attendre **6 créations prévues, 2 lignes ignorées, 0 erreur**. Les deux lignes ignorées sont le second `salaoui` et `temoin01`. Si le résultat diffère, vérifier les logins et groupes avant d'agir. La simulation s'affiche uniquement au terminal.

~~~
sudo ./creer_comptes.sh etudiants.csv
sudo ./creer_comptes.sh etudiants.csv
sudo ./tests/verifier.sh
~~~

Le deuxième import doit indiquer **0 créé, 8 ignorés, 0 erreur**. Faire les contrôles avant la première connexion des étudiants, car le mot de passe initial doit encore être expiré.

## Format d’entrée et règles de gestion

Fichier UTF-8 simple, avec en-tête, quatre champs et trois séparateurs par ligne. Les champs contenant un point-virgule ou des guillemets CSV complexes ne sont pas pris en charge. Les fins de ligne Windows, le BOM UTF-8 et la dernière ligne sans saut de ligne sont acceptés.

~~~
login;nom;prenom;groupe
salaoui;Alaoui;Sara;gi1
~~~

- Login de 3 à 16 lettres minuscules ou chiffres. Le script exclut les noms entièrement numériques pour éviter la confusion avec un UID.
- Classe dont le nom commence par une minuscule, suivie de lettres minuscules, chiffres, tirets ou tirets bas. Examiner le CSV avant tout import root et réserver les groupes à des classes. Le script exclut les groupes système de bas GID et plusieurs groupes privilégiés courants.
- `useradd` fixe le groupe principal, le commentaire « Prénom Nom », le shell `/bin/bash` et le dossier `/home/login` en `700`. Un compte existant conserve ses propriétés.
- `openssl rand` produit un mot de passe par création. `chpasswd` le lit sur l’entrée standard. `chage -d 0` impose son renouvellement à la première connexion.
- Le SGID de `/srv/groupes/<groupe>` transmet le groupe aux nouveaux fichiers. L’ACL par défaut accorde l’écriture aux membres sur les fichiers ordinaires créés en mode usuel. Les autres classes sont exclues.

| Sortie de l’import | Interprétation |
| --- | --- |
| 0 | Succès, aide ou simulation valide |
| 1 | Droits root manquants |
| 2 | Argument, fichier ou en-tête incorrect |
| 3 | Erreur de traitement, consulter le bilan et le journal |

Les erreurs d'une ligne ne bloquent pas les lignes valides suivantes. En cas de configuration incomplète après `useradd`, le script tente de verrouiller le compte et signale l’incident. Vérifier ce compte avant toute reprise, car l'import ignore les logins existants.

## Fichiers sensibles

| Emplacement | Contenu |
| --- | --- |
| `/var/log/creer_comptes.log` | Opérations horodatées et bilan |
| `/root/identifiants_etudiants.csv` | `login;mot_de_passe`, propriétaire root, mode 600 |
| `/root/.mini-projet-linux/` | Verrou et registre des comptes créés, sans mot de passe |
| `/var/log/sauvegarde_homes.log` | Exécutions et rotation |
| `/var/backups/etudiants/` | Sept dernières sauvegardes du projet |

Ne jamais publier le fichier des mots de passe, le journal brut, les archives ou une trace `bash -x`. Contrôler les droits avec `stat`. Transmettre les identifiants individuellement par un canal confidentiel et retirer les secrets initiaux dès qu’ils sont devenus inutiles.

## Sauvegarde quotidienne

Tester une exécution manuelle. Installer ensuite une copie protégée et éditer la crontab de **root**. Réinstaller la copie après chaque modification du script.

~~~
sudo ./sauvegarde_homes.sh
sudo install -o root -g root -m 750 sauvegarde_homes.sh /usr/local/sbin/sauvegarde_homes.sh
sudo systemctl enable --now cron
sudo crontab -e
~~~

Ajouter une seule fois la ligne suivante, sans écraser les autres tâches.

~~~cron
0 2 * * * /usr/local/sbin/sauvegarde_homes.sh
~~~

Vérifier `sudo crontab -l` et l’heure locale de la VM. Elle doit être allumée à 02 h 00. Les archives contiennent `home/` et `srv/groupes/`. Pour une restauration de test, extraire dans un répertoire temporaire, jamais directement dans la racine.

## Bonus et nettoyage

L'import propose `-h` et valide les logins. Le script de retrait simule par défaut. Il exige un enregistrement du projet, le même UID et le même répertoire personnel. Il archive et relit le dossier avant d’appeler `userdel -r`. Les archives individuelles sont distinctes de la rotation quotidienne.

~~~
sudo ./supprimer_comptes.sh -n etudiants.csv
~~~

**Action destructive uniquement sur la VM de test, après contrôle de la liste et de l’instantané** — `sudo ./supprimer_comptes.sh --confirmer etudiants.csv`. Les groupes, fichiers partagés, archives et le témoin sont conservés. Pour retrouver l’état initial complet, sauvegarder d’abord le travail hors de la VM puis restaurer l’instantané.
