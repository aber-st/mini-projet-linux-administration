#!/bin/bash
# Parties A et B : importer un fichier de scolarité et préparer les espaces partagés.
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
umask 077
journal=/var/log/creer_comptes.log
secrets=/root/identifiants_etudiants.csv
registre=/root/.mini-projet-linux
simulation=0
crees=0 ignores=0 erreurs=0
declare -A groupes=() comptes=()

aide() {
    cat <<'FIN'
Usage : sudo ./creer_comptes.sh [-n] fichier.csv
  -n  Prévoir les opérations sans écrire sur le système.
  -h  Afficher cette aide, même sans droits root.
CSV UTF-8 simple, sans guillemets, avec l'en-tête login;nom;prenom;groupe
Exemple : salaoui;Alaoui;Sara;gi1
Login : 3 à 16 minuscules ASCII ou chiffres, dont au moins une lettre.
Utiliser uniquement des groupes de classe validés par l'administrateur.
Les comptes existants sont ignorés. Les nouveaux mots de passe expirent
à la première connexion et sont conservés dans /root/identifiants_etudiants.csv.
Codes : 0 succès, 1 droits, 2 usage ou fichier, 3 incident de traitement.
FIN
}

while getopts ':nh' option; do
    case $option in
        n) simulation=1 ;;
        h) aide; exit 0 ;;
        *) aide >&2; exit 2 ;;
    esac
done
shift $((OPTIND - 1))
if (( EUID != 0 )); then
    echo "Erreur : droits root nécessaires (sudo)." >&2
    exit 1
fi
if [[ $# != 1 || ! -f ${1:-} || ! -r ${1:-} ]]; then
    aide >&2
    exit 2
fi

# Un descripteur réservé au CSV évite qu'une commande lise la ligne suivante.
exec 3< "$1" || exit 2
entete=''
IFS= read -r entete <&3 || [[ -n $entete ]] || { aide >&2; exit 2; }
entete=${entete#$'\xef\xbb\xbf'}
if [[ ${entete%$'\r'} != 'login;nom;prenom;groupe' ]]; then
    echo "Erreur : en-tête absent ou incorrect." >&2
    aide >&2
    exit 2
fi

noter() {
    if (( simulation )); then
        printf '[SIMULATION] %s\n' "$*"
    else
        printf '%s\n' "$*"
        printf '[%(%F %T)T] %s\n' -1 "$*" >> "$journal" || exit 3
    fi
}

incident() {
    ((++erreurs))
    noter "ERREUR ligne $numero — $*" >&2
}

if (( ! simulation )); then
    # Le nettoyage utilise le même verrou. Aucun fichier n'est ouvert en écriture avec -n.
    mkdir -p "$registre"
    exec 9> "$registre/verrou"
    flock -n 9 || { echo "Import ou nettoyage en cours." >&2; exit 3; }
    touch "$journal" "$secrets"
    chown root:root "$journal" "$secrets"
    chmod 600 "$journal" "$secrets"
    if [[ ! -s $secrets ]]; then
        printf 'login;mot_de_passe\n' > "$secrets"
    fi
    for outil in setfacl openssl useradd groupadd chpasswd chage; do
        command -v "$outil" >/dev/null || { noter "Outil manquant : $outil" >&2; exit 3; }
    done
fi

# Le SGID transmet le groupe. L'ACL par défaut permet aussi l'écriture collective.
preparer_groupe() {
    local g=$1 dossier="/srv/groupes/$1" fiche gid
    case $g in docker|lxd|libvirt|sudo|wheel|adm|disk|root) return 1 ;; esac
    if [[ -e $dossier && ! -d $dossier ]]; then return 1; fi
    [[ ! -L /srv/groupes && ! -L $dossier ]] || return 1
    if fiche=$(getent group "$g"); then
        IFS=: read -r _ _ gid _ <<< "$fiche"
        # Écarter les groupes système et les groupes d'administration courants.
        (( gid >= 1000 && gid != 65534 )) || return 1
    elif (( simulation )); then
        noter "Créer le groupe $g"
    else
        groupadd "$g" || return 1
        noter "Groupe créé : $g"
    fi
    if (( simulation )); then
        noter "Préparer $dossier (root:$g, 2770 et ACL par défaut)"
    else
        if [[ ! -d /srv/groupes ]]; then
            install -d -m 755 /srv/groupes || return 1
        fi
        mkdir -p "$dossier" || return 1
        chown "root:$g" "$dossier" || return 1
        chmod 2770 "$dossier" || return 1
        setfacl -d -m u::rwx,g::rwx,o::--- "$dossier" || return 1
        noter "Partage prêt : $dossier (2770, SGID et ACL)"
    fi
}

# Le registre privé associe chaque nouveau login à son UID et à son dossier.
# Les mots de passe ne passent ni par les arguments de commande ni par le journal.
configurer_compte() {
    local mdp uid empreinte
    uid=$(id -u "$login") || return 1
    empreinte=$(stat -c '%d:%i' "$home") || return 1
    printf '%s %s\n' "$uid" "$empreinte" > "$registre/$login.compte" || return 1
    chmod 700 "$home" || return 1
    mdp=$(openssl rand -base64 12) || return 1
    printf '%s:%s\n' "$login" "$mdp" | chpasswd || return 1
    chage -d 0 "$login" || return 1
    printf '%s;%s\n' "$login" "$mdp" >> "$secrets" || return 1
}

noter "Début de l'import"
numero=1
while IFS= read -r ligne <&3 || [[ -n $ligne ]]; do
    ((++numero))
    ligne=${ligne%$'\r'}
    [[ $ligne =~ ^[[:space:]]*$ ]] && continue
    separateurs=${ligne//[!;]/}
    IFS=';' read -r login nom prenom groupe <<< "$ligne"
    if [[ ${#separateurs} != 3 || ! $nom =~ [^[:space:]] || ! $prenom =~ [^[:space:]] ||
          $nom$prenom =~ [[:cntrl:]:,] ]]; then
        incident "quatre champs requis, nom et prénom sans caractères de contrôle, deux-points ou virgule"
        continue
    fi
    if [[ ! $login =~ ^[a-z0-9]{3,16}$ || $login =~ ^[0-9]+$ ]]; then
        incident "login invalide (voir -h)"
        continue
    fi
    if [[ ! $groupe =~ ^[a-z][a-z0-9_-]{0,30}$ ]]; then
        incident "nom de groupe invalide"
        continue
    fi

    if [[ ! -v groupes[$groupe] ]]; then
        if ! preparer_groupe "$groupe"; then
            incident "groupe ou partage refusé ou impossible : $groupe"
            continue
        fi
        groupes[$groupe]=1
    fi
    if [[ -v comptes[$login] ]] || id "$login" &>/dev/null; then
        ((++ignores))
        noter "IGNORÉ : $login (compte existant ou doublon)"
        continue
    fi
    home="/home/$login"
    if [[ -e $home || -L $home ]]; then
        incident "$home existe déjà sans compte correspondant"
        continue
    fi
    if (( simulation )); then
        noter "Créer $login ($prenom $nom, $groupe), $home 700, /bin/bash, mot de passe temporaire"
    elif ! useradd -m -d "$home" -s /bin/bash -c "$prenom $nom" -g "$groupe" "$login"; then
        incident "échec de useradd pour $login"
        continue
    elif ! configurer_compte; then
        # Ne jamais supprimer automatiquement des données après une erreur.
        if usermod -L "$login"; then
            incident "$login incomplet et verrouillé, vérifier avant de reprendre"
        else
            incident "URGENT : vérifier immédiatement le verrouillage de $login"
        fi
        continue
    else
        noter "CRÉÉ : $login ($groupe), $home 700, /bin/bash, changement obligatoire"
    fi
    comptes[$login]=1
    ((++crees))
done
exec 3<&-

libelle="créés"
if (( simulation )); then libelle="à créer"; fi
noter "Bilan — $libelle : $crees | ignorés : $ignores | erreurs : $erreurs"
if (( erreurs > 0 )); then exit 3; fi
exit 0
