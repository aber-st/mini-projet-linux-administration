#!/bin/bash
# Partie C : une exécution manuelle ou via la crontab de root.
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C
umask 077
dossier=/var/backups/etudiants
journal=/var/log/sauvegarde_homes.log
temporaire=''

if (( EUID != 0 )); then echo "Droits root requis." >&2; exit 1; fi
if (( $# != 0 )); then echo "Usage : sudo $0" >&2; exit 2; fi

noter() {
    printf '[%(%F %T)T] %s\n' -1 "$*" | tee -a "$journal"
}

terminer() {
    local code=$?
    if [[ -n $temporaire ]]; then rm -f -- "$temporaire"; fi
    if (( code != 0 )); then noter "ÉCHEC de la sauvegarde (code $code)" >&2; fi
}

trap terminer EXIT
trap 'exit 3' INT TERM HUP
noter "Début de la sauvegarde"
exec 9> /run/sauvegarde_homes.lock
flock -n 9 || { noter "Autre sauvegarde en cours"; exit 3; }
for source in /home /srv/groupes; do
    if [[ ! -d $source || -L $source ]]; then
        noter "Source absente ou lien symbolique : $source"
        exit 3
    fi
done
install -d -m 700 -o root -g root "$dossier"
cd "$dossier"

# Les nanosecondes distinguent deux exécutions dans la même seconde.
archive="etudiants_$(date +%Y%m%d_%H%M%S_%N).tar.gz"
[[ ! -e $archive ]] || { noter "Nom déjà utilisé : $archive"; exit 3; }
temporaire=$(mktemp .en-cours.XXXXXXXX)
tar --acls -czf "$temporaire" -C / home srv/groupes 2>> "$journal"
# Lire le flux en entier et exiger les deux entrées avant publication.
tar -tzf "$temporaire" 2>> "$journal" |
    awk '$0=="home/" {h=1} $0=="srv/groupes/" {g=1} END {exit !(h && g)}'
mv -- "$temporaire" "$archive"
temporaire=''
noter "Archive vérifiée : $archive"

# Le tri lexicographique des dates fixes donne l'ordre chronologique.
# Restreindre la rotation aux fichiers réguliers portant le format du projet.
archives=()
for fichier in etudiants_*.tar.gz; do
    if [[ -f $fichier && ! -L $fichier &&
          $fichier =~ ^etudiants_[0-9]{8}_[0-9]{6}_[0-9]{9}\.tar\.gz$ ]]; then
        archives+=("$fichier")
    fi
done
for ((i=0; i<${#archives[@]}-7; i++)); do
    rm -- "${archives[i]}"
    noter "Ancienne archive retirée : ${archives[i]}"
done
noter "Sauvegarde terminée — $((${#archives[@]} - i)) archive(s) conservée(s)"
