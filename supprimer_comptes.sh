#!/bin/bash
# Bonus et nettoyage de la VM : limiter userdel aux comptes tracés par l'import.
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
umask 077
registre=/root/.mini-projet-linux
archives=/var/backups/retraits-etudiants
journal=/var/log/supprimer_comptes.log
secrets=/root/identifiants_etudiants.csv
usage() {
    echo "Usage : sudo $0 [-n|--confirmer] fichier.csv"
    echo "Simulation par défaut. --confirmer archive puis supprime les comptes du registre."
    echo "Les groupes et les partages sont conservés."
}
mode=-n
case ${1:-} in
    -h) usage; exit 0 ;;
    -n|--confirmer) mode=$1; shift ;;
esac
if (( EUID != 0 )); then echo "Droits root requis." >&2; exit 1; fi
if [[ $# != 1 || ! -f ${1:-} || ! -r ${1:-} ]]; then usage >&2; exit 2; fi
exec 3< "$1"
IFS= read -r entete <&3 || exit 2
entete=${entete#$'\xef\xbb\xbf'}
[[ ${entete%$'\r'} == 'login;nom;prenom;groupe' ]] || exit 2
[[ -d $registre ]] || { echo "Aucun registre de création. Aucun retrait."; exit 0; }

noter() {
    if [[ $mode == -n ]]; then
        printf '[SIMULATION] %s\n' "$*"
    else
        printf '%s\n' "$*"
        printf '[%(%F %T)T] %s\n' -1 "$*" >> "$journal" || exit 3
    fi
}

if [[ $mode == --confirmer ]]; then
    exec 9> "$registre/verrou"
    flock -n 9 || { echo "Import ou nettoyage en cours." >&2; exit 3; }
    install -d -m 700 "$archives"
fi

# Refuser un compte renommé, réattribué, privilégié ou au home remplacé.
correspond() {
    local uid empreinte fiche actuel dossier
    read -r uid empreinte < "$registre/$login.compte" || return 1
    fiche=$(getent passwd "$login") || return 1
    IFS=: read -r _ _ actuel _ _ dossier _ <<< "$fiche"
    [[ $actuel == "$uid" && $uid -ge 1000 && $uid != 65534 &&
       $dossier == "/home/$login" && -d $dossier && ! -L $dossier &&
       $(stat -c '%u:%d:%i' "$dossier") == "$uid:$empreinte" ]]
}

retirer() {
    local archive temporaire
    # Un fichier unique par retrait évite d'écraser une archive antérieure.
    archive=$(mktemp --suffix=.tar.gz "$archives/$login-XXXXXXXX") || return 1
    if ! tar --acls -czf "$archive" -C /home "$login" ||
       ! tar -tzf "$archive" >/dev/null ||
       ! tar -tzf "$archive" "$login/" >/dev/null; then
        noter "Archive inutilisable : $archive. Compte conservé."
        return 1
    fi
    noter "Archive vérifiée : $archive"
    correspond || return 1
    userdel -r "$login" || return 1
    noter "Compte supprimé : $login"
    rm -- "$registre/$login.compte" || return 1
    if [[ -f $secrets ]]; then
        temporaire=$(mktemp /root/.retrait.XXXXXXXX) || return 1
        awk -F';' -v login="$login" '$1 != login' "$secrets" > "$temporaire" || return 1
        mv -- "$temporaire" "$secrets" || return 1
    fi
}

declare -A vus=()
erreurs=0
while IFS= read -r ligne <&3 || [[ -n $ligne ]]; do
    ligne=${ligne%$'\r'}
    [[ $ligne =~ ^([a-z0-9]{3,16})\;[^\;]+\;[^\;]+\;[a-z][a-z0-9_-]{0,30}$ ]] || continue
    login=${BASH_REMATCH[1]}
    [[ -v vus[$login] ]] && continue
    vus[$login]=1
    if [[ ! -f $registre/$login.compte ]]; then
        noter "Ignoré : $login est absent du registre"
    elif ! correspond; then
        noter "Refus : identité ou dossier différent pour $login" >&2
        ((++erreurs))
    elif [[ $mode == -n ]]; then
        noter "Archiver et vérifier /home/$login avant de supprimer $login"
    elif ! retirer; then
        noter "Incident de retrait : vérifier le compte et les fichiers de $login" >&2
        ((++erreurs))
    fi
done
noter "Fin du nettoyage — erreurs : $erreurs"
if (( erreurs )); then exit 3; fi
