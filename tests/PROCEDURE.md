# Refaire les tests dans une VM Ubuntu

**Abir Stitou · Guide pratique**

Ces commandes s’exécutent dans le terminal Bash de la VM, depuis la racine du dépôt. Les résultats ci-dessous décrivent le jeu d’essai livré. Les captures du rapport proviennent d’une session Ubuntu isolée en mémoire. Une VM installée peut conserver ses comptes et sa crontab après redémarrage.

## 1. Préparer et contrôler le code

Créer un instantané VirtualBox avant toute modification. Garder une copie du dépôt hors de la VM. Utiliser une session ordinaire avec accès à `sudo`. Extraire l’archive du projet dans son dossier personnel ou cloner le dépôt. Ouvrir un terminal dans le dossier qui contient `etudiants.csv`.

~~~bash
pwd
ls
sudo apt update
sudo apt install -y acl openssl shellcheck cron util-linux
chmod +x ./*.sh tests/*.sh
for f in ./*.sh tests/*.sh; do bash -n "$f" || break; done
shellcheck ./*.sh tests/*.sh
echo "$?"
./creer_comptes.sh -h
~~~

`bash -n` analyse la syntaxe. ShellCheck complète cette lecture en signalant notamment les substitutions dangereuses. Le code de sortie est celui de la commande précédente, donc afficher `$?` immédiatement. Une sortie vide et un code 0 indiquent une analyse sans diagnostic.

## 2. Créer la situation de départ

~~~bash
for login in salaoui ybenali achraibi sidrissi otazi nelfassi temoin01; do
    id "$login"
done
getent group gi1 gi2 gi3
~~~

Si un des six étudiants est déjà présent ou si une classe sert à autre chose, revenir à une VM de test propre. Ne jamais effacer un compte inconnu. Si le témoin est absent, créer ce seul compte de contrôle.

~~~bash
sudo useradd -m -s /bin/bash temoin01
getent passwd temoin01
~~~

Le nom de famille « El Fassi » teste les espaces. La ligne vide ne doit pas modifier le bilan. `salaoui` se répète dans la liste. `temoin01` existe avant le premier import.

## 3. Simuler, puis provoquer les erreurs

~~~bash
sudo ./creer_comptes.sh -n etudiants.csv
id salaoui
getent group gi1
sudo test ! -e /root/identifiants_etudiants.csv && echo "Pas de fichier secret"
sudo test ! -e /var/log/creer_comptes.log && echo "Pas de journal créé"
~~~

Attendre 6 créations prévues, 2 ignorés et 0 erreur. Sur la VM propre, `id` doit encore signaler l’absence de Sara et le groupe doit être absent. Les tableaux associatifs mémorisent les créations prévues sans écrire les comptes.

~~~bash
./creer_comptes.sh etudiants.csv
echo "$?"
sudo ./creer_comptes.sh
echo "$?"
sudo ./creer_comptes.sh absent.csv
echo "$?"
sudo ./creer_comptes.sh -n tests/etudiants_erreurs.csv
echo "$?"
~~~

Les codes attendus sont 1, 2, 2 et 3. Le fichier volontairement incorrect teste la longueur, les majuscules, le tiret et les champs absents. Sa dernière ligne doit encore être traitée. Conserver `-n` pour ne pas créer de septième étudiant.

Pour tester un fichier Windows avec BOM, une ligne vide et une dernière ligne sans retour, dans Bash uniquement.

~~~bash
essai=$(mktemp)
printf '\xef\xbb\xbflogin;nom;prenom;groupe\r\n\r\nexemple;El Fassi;Nadia;gi3\r\ndernier;Test;Fin;gi4' > "$essai"
sudo ./creer_comptes.sh -n "$essai"
~~~

Attendre 2 créations prévues. `read` peut renvoyer un échec avec une dernière ligne non vide. La condition de boucle récupère quand même son contenu.

## 4. Importer et vérifier la relance

~~~bash
sudo ./creer_comptes.sh etudiants.csv
sudo ./creer_comptes.sh etudiants.csv
sudo ./tests/verifier.sh
getent passwd salaoui
id salaoui
getent passwd temoin01
sudo chage -l salaoui
sudo stat -c '%a %U:%G %n' /home/salaoui /root/identifiants_etudiants.csv /srv/groupes/gi1
sudo tail -n 4 /var/log/creer_comptes.log
~~~

La seconde exécution doit ignorer les huit lignes non vides. Le même témoin doit garder son UID, son groupe et son dossier d’origine. Les modes attendus sont 700, 600 et 2770. Ne pas afficher les mots de passe. Le vérificateur est prévu **avant** leur renouvellement.

## 5. Prouver les droits du groupe

`setpriv` permet à l’administrateur de lancer un test sous l’UID et les groupes de l’étudiant sans utiliser sa connexion interactive, qui impose un changement de mot de passe.

~~~bash
getfacl -p /srv/groupes/gi1
sudo setpriv --reuid=salaoui --regid=gi1 --init-groups bash -c \
  'umask 022; echo Bonjour > /srv/groupes/gi1/equipe.txt'
sudo setpriv --reuid=ybenali --regid=gi1 --init-groups bash -c \
  'echo "Bien recu" >> /srv/groupes/gi1/equipe.txt'
sudo ls -l /srv/groupes/gi1/equipe.txt
sudo cat /srv/groupes/gi1/equipe.txt
sudo setpriv --reuid=achraibi --regid=gi2 --init-groups ls /srv/groupes/gi1
~~~

Les deux messages doivent apparaître. Le fichier appartient à `salaoui:gi1`. La dernière commande doit échouer avec un refus d’accès. Tester en root masquerait ce refus.

## 6. Contrôler les archives et cron

Vérifier l’espace libre avant de produire huit copies. Utiliser une VM légère sans données personnelles. La rotation ne concerne que les archives du projet.

~~~bash
df -h /var/backups
sudo ./sauvegarde_homes.sh
for i in {2..8}; do sudo ./sauvegarde_homes.sh || break; done
sudo ls -lh /var/backups/etudiants/
sudo tail -n 5 /var/log/sauvegarde_homes.log
sudo install -o root -g root -m 750 sauvegarde_homes.sh /usr/local/sbin/sauvegarde_homes.sh
sudo systemctl enable --now cron
sudo crontab -e
~~~

Pour tester le déclenchement, ajouter temporairement `* * * * * /usr/local/sbin/sauvegarde_homes.sh` à la crontab de root. Attendre un passage de minute et vérifier le nouveau journal. **Remplacer** ensuite la ligne temporaire, en conservant les tâches sans rapport avec le projet.

~~~cron
0 2 * * * /usr/local/sbin/sauvegarde_homes.sh
~~~

~~~bash
sudo crontab -l
sudo ./tests/verifier.sh --sauvegarde
~~~

Une rotation réussie laisse sept archives. Le vérificateur relit la dernière et contrôle les deux arborescences. Le test minute valide le déclenchement sans attendre la nuit.

## 7. Nettoyer et rendre le projet

~~~bash
sudo ./supprimer_comptes.sh -n etudiants.csv
~~~

Vérifier les six noms et la mention du témoin ignoré. Si les comptes fictifs doivent être supprimés, utiliser uniquement dans cette VM `sudo ./supprimer_comptes.sh --confirmer etudiants.csv`. Contrôler `id temoin01` et `sudo ls -l /var/backups/retraits-etudiants/`. Ne pas utiliser une suppression globale sur les noms du CSV.

Avant Classroom, lire le rapport, vérifier son nombre de pages et les captures. Vérifier `git status` et `git ls-files`. Publier seulement les scripts, les jeux d’essai fictifs, la documentation et les captures relues. Tester l’accès du professeur au dépôt. Déposer son lien dans Classroom.
