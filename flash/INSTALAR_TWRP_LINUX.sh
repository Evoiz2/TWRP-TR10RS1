#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Instalador Fastboot de TWRP 3.7.0_9-0 (Kernel 6.6 LTS)
# Para Canaima / ECS TR10RS1 (TR10RS1_1 / Intel Bay Trail baylake)
#
# Flashea por defecto:
#   1) ESP      <- esp.img (si existe junto al script y no se usa --recovery-only)
#   2) recovery <- twrp_recovery.img
#
# Luego ejecuta 'fastboot oem reboot recovery' para entrar directo a TWRP.
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ESP_IMG="$SCRIPT_DIR/esp.img"
TWRP_IMG="$SCRIPT_DIR/twrp_recovery.img"
MAX_RECOVERY_BYTES=25165824

CHECK_DEVICE=true
FLASH_ESP="auto"
DRY_RUN=false
ASSUME_YES=false

usage() {
  cat <<EOF
Uso: $(basename "$0") [opciones]

Flashea TWRP 3.7.0_9-0 (twrp_recovery.img) y opcionalmente esp.img
en la tablet Canaima / ECS TR10RS1 (baylake / TR10RS1_1).

Opciones:
  --recovery-only  Flashea solo recovery (omite esp.img; util si ya usas ROM 8.1/11).
  --force          Omite la verificacion de dispositivo (getvar product/kernel).
  --dry-run        Valida los archivos y muestra los comandos sin ejecutarlos.
  -y, --yes        No pide confirmacion interactiva.
  -h, --help       Muestra esta ayuda.

Variable de entorno:
  FASTBOOT         Ruta al binario fastboot.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --recovery-only)
      FLASH_ESP=false
      ;;
    --force)
      CHECK_DEVICE=false
      ;;
    --dry-run)
      DRY_RUN=true
      ;;
    -y|--yes)
      ASSUME_YES=true
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: opcion desconocida '$1'." >&2
      echo "Usa --help para ver las opciones disponibles." >&2
      exit 1
      ;;
  esac
  shift
done

if [ -z "${FASTBOOT:-}" ]; then
  if [ -x "$SCRIPT_DIR/fastboot" ]; then
    FASTBOOT="$SCRIPT_DIR/fastboot"
  elif [ -x "$SCRIPT_DIR/../../ANDROID-SDK-LINUX/platform-tools-linux/fastboot" ]; then
    FASTBOOT="$SCRIPT_DIR/../../ANDROID-SDK-LINUX/platform-tools-linux/fastboot"
  else
    FASTBOOT="fastboot"
  fi
fi

require_file() {
  if [ ! -s "$1" ]; then
    echo "Error: falta el archivo requerido o esta vacio: $1" >&2
    exit 1
  fi
}

run_fb() {
  if [ "$DRY_RUN" = true ]; then
    printf '[dry-run] %q' "$FASTBOOT"
    for arg in "$@"; do
      if [[ "$arg" == "$SCRIPT_DIR/"* ]]; then
        printf ' %q' "./${arg#"$SCRIPT_DIR"/}"
      else
        printf ' %q' "$arg"
      fi
    done
    printf '\n'
  else
    echo "+ $FASTBOOT $*"
    "$FASTBOOT" "$@"
  fi
}

get_fb_var() {
  local var="$1"
  local out
  out="$("$FASTBOOT" getvar "$var" 2>&1 || true)"
  printf '%s\n' "$out" | tr -d '\r' | sed -E 's/^\(bootloader\)[[:space:]]*//' | awk -F':' -v k="$var" '
    {
      key=$1
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", key)
      if (tolower(key) == tolower(k)) {
        val=$2
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", val)
        print val
        exit
      }
    }'
}

echo ""
echo "****************************************************"
echo "*** Instalar TWRP 3.7.0_9-0 (Kernel 6.6 LTS)     ***"
echo "*** Canaima / ECS TR10RS1 (Droidboot / Fastboot) ***"
echo "****************************************************"
echo ""

if ! command -v "$FASTBOOT" >/dev/null 2>&1 && [ ! -x "$FASTBOOT" ]; then
  echo "Error: no se encontro '$FASTBOOT'." >&2
  echo "Instala android-tools/fastboot o copia el binario junto a este script." >&2
  exit 1
fi

require_file "$TWRP_IMG"
TWRP_SIZE="$(stat -c %s "$TWRP_IMG" 2>/dev/null || wc -c < "$TWRP_IMG")"
if [ "$TWRP_SIZE" -gt "$MAX_RECOVERY_BYTES" ]; then
  echo "Error: twrp_recovery.img ($TWRP_SIZE bytes) excede el limite de 24 MiB de /recovery." >&2
  exit 1
fi

if [ "$FLASH_ESP" = "auto" ]; then
  if [ -s "$ESP_IMG" ]; then
    FLASH_ESP=true
  else
    FLASH_ESP=false
  fi
fi

echo "Fastboot  : $FASTBOOT"
echo "Recovery  : $TWRP_IMG ($TWRP_SIZE bytes)"
if [ "$FLASH_ESP" = true ]; then
  echo "ESP       : $ESP_IMG"
else
  echo "ESP       : omitido (--recovery-only o esp.img ausente)"
fi
echo ""
echo "NOTA: Este paso NO borra tus datos (/data) ni modifica la tabla GPT."
echo ""

if [ "$DRY_RUN" = false ] && [ "$ASSUME_YES" = false ]; then
  read -r -p "Deseas continuar? Escribe SI para confirmar: " CONFIRM
  CONFIRM_NORM="$(printf '%s' "$CONFIRM" | tr '[:lower:]' '[:upper:]' | tr -d '[:space:]')"
  case "$CONFIRM_NORM" in
    SI|S|Y|YES) ;;
    *)
      echo "Operacion cancelada por el usuario."
      exit 0
      ;;
  esac
  echo ""
fi

echo "Asegurate de que la tablet este en modo Droidboot (Fastboot):"
echo "  1) Apaga la tablet completamente."
echo "  2) Manten presionado [Power] + [Vol+] hasta entrar en Droidboot"
echo "     (o ejecuta 'adb reboot bootloader' desde Android)."
echo "  3) Conectala al PC por cable USB."
echo ""

if [ "$DRY_RUN" = false ]; then
  echo "Verificando dispositivo en modo fastboot..."
  DEVICES_OUT="$("$FASTBOOT" devices 2>&1 || true)"
  if [ -z "$(printf '%s\n' "$DEVICES_OUT" | awk 'NF >= 2 { print $1; exit }')" ]; then
    echo "Error: no se detecto ninguna tablet en modo fastboot." >&2
    echo "Verifica el cable USB, las reglas udev (o ejecuta con sudo)." >&2
    exit 1
  fi
  echo "Dispositivo detectado:"
  printf '%s\n' "$DEVICES_OUT"
  echo ""

  if [ "$CHECK_DEVICE" = true ]; then
    DEV_PRODUCT="$(get_fb_var product)"
    DEV_KERNEL="$(get_fb_var kernel)"
    echo "getvar product : ${DEV_PRODUCT:-<vacio>}"
    echo "getvar kernel  : ${DEV_KERNEL:-<vacio>}"

    PROD_LC="$(printf '%s' "$DEV_PRODUCT" | tr '[:upper:]' '[:lower:]')"
    KERN_LC="$(printf '%s' "$DEV_KERNEL" | tr '[:upper:]' '[:lower:]')"
    if { [ "$PROD_LC" != "baylake" ] && [ "$PROD_LC" != "tr10rs1_1" ]; } || \
       { [ -n "$KERN_LC" ] && [ "$KERN_LC" != "droidboot" ]; }; then
      echo "" >&2
      echo "Error: dispositivo incompatible." >&2
      echo "Se esperaba product='baylake' o 'TR10RS1_1' y kernel='droidboot'." >&2
      echo "Si estas completamente seguro, usa --force para omitir esta comprobacion." >&2
      exit 1
    fi
    echo "Dispositivo verificado correctamente (TR10RS1 / $DEV_PRODUCT)."
    echo ""
  fi
else
  echo "[dry-run] Omitiendo deteccion USB y verificacion getvar."
  echo ""
fi

if [ "$FLASH_ESP" = true ]; then
  echo "Flasheando ESP y TWRP..."
  run_fb flash ESP "$ESP_IMG"
else
  echo "Flasheando TWRP en /recovery..."
fi
run_fb flash recovery "$TWRP_IMG"

echo "Reiniciando automaticamente en TWRP (oem reboot recovery)..."
REBOOT_OK=true
if ! run_fb oem reboot recovery; then
  REBOOT_OK=false
fi

echo ""
echo "****************************************************"
echo "*** LISTO! TWRP 3.7.0_9-0 instalado con exito.   ***"
echo "****************************************************"
echo ""
if [ "$REBOOT_OK" = true ]; then
  echo "La tablet se esta reiniciando automaticamente en TWRP."
  echo "(Si sigue en Droidboot, elige RECOVERY con [Vol+] / [Vol-] y pulsa [Power].)"
else
  echo "AVISO: No se pudo reiniciar automaticamente en TWRP."
  echo "En Droidboot, usa [Vol+] / [Vol-] para elegir RECOVERY y pulsa [Power]."
fi
echo ""
