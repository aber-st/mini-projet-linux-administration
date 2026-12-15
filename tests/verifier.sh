#!/bin/bash
# Contrôles en lecture seule, avant la première connexion des six étudiants.
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
if (( EUID != 0 )); then echo "Droits root requis." >&2; exit 1; fi
if (( $# > 1 )) || [[ -n ${1:-} && $1 != --sauvegarde ]]; then
    echo "Usage : sudo $0 [--sauvegarde]" >&2
    exit 2
fi

erreurs=0
controle() {
    local titre=$1
    shift
    if "$@"; then
        printf 'OK   %s\n' "$titre"
    else
        printf 'NON  %s\n' "$titre" >&2
        ((++erreurs))
    fi
}

compte() {
    local login=$1 groupe=$2 nom=$3
    [[ $(id -gn "$login") == "$groupe" &&
       $(getent passwd "$login" | cut -d: -f5-7) == "$nom:/home/$login:/bin/bash" &&
       $(stat -c '%a:%U' "/home/$login") == "700:$login" &&
       $(getent shadow "$login" | cut -d: -f3) == 0 ]]
}

partage() {
    local dossier="/srv/groupes/$1"
    [[ $(stat -c '%a:%U:%G' "$dossier") == "2770:root:$1" ]] &&
        getfacl -cp "$dossier" | grep -Fx 'default:group::rwx' >/dev/null
}

secrets() {
    local fichier=/root/identifiants_etudiants.csv
    [[ $(stat -c '%a:%U' "$fichier") == 600:root ]] || return 1
    # Comparer les valeurs en mémoire, sans afficher de mot de passe.
    awk -F';' '
        NR==1 {if ($0!="login;mot_de_passe") exit 1; next}
        NR==FNR {
            if (NF!=2 || !$2 || vus[$1]++ || mdp[$2]++) exit 1
            next
        }
        {for (m in mdp) if (index($0,m)) exit 1}
        END {
            split("salaoui ybenali achraibi sidrissi otazi nelfassi", noms, " ")
            for (i in noms) if (vus[noms[i]]!=1) exit 1
            if ("temoin01" in vus) exit 1
        }' "$fichier" /var/log/creer_comptes.log
}

rotation() {
    local liste
    shopt -s nullglob
    local fichiers=(/var/backups/etudiants/etudiants_*.tar.gz)
    (( ${#fichiers[@]} == 7 )) || return 1
    liste=$(tar -tzf "${fichiers[-1]}") || return 1
    grep -Fx 'home/' <<< "$liste" >/dev/null &&
        grep -Fx 'srv/groupes/' <<< "$liste" >/dev/null
}

controle salaoui compte salaoui gi1 'Sara Alaoui'
controle ybenali compte ybenali gi1 'Youssef Benali'
controle otazi compte otazi gi1 'Omar Tazi'
controle achraibi compte achraibi gi2 'Amine Chraibi'
controle sidrissi compte sidrissi gi2 'Salma Idrissi'
controle nelfassi compte nelfassi gi3 'Nadia El Fassi'
for groupe in gi1 gi2 gi3; do controle "SGID et ACL de $groupe" partage "$groupe"; done
controle "Identifiants privés, uniques et absents du journal" secrets
if [[ ${1:-} == --sauvegarde ]]; then
    controle "7 archives et deux sources dans la dernière" rotation
    controle "Crontab de root à 02 h" grep -Fxq \
        '0 2 * * * /usr/local/sbin/sauvegarde_homes.sh' <<< "$(crontab -l)"
fi
echo "Échecs : $erreurs"
if (( erreurs > 0 )); then exit 3; fi
