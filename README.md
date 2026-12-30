# TWRP 3.7.0_9-0 (Kernel 6.6 LTS) para Canaima / ECS TR10RS1

**Team Win Recovery Project (TWRP `3.7.0_9-0`)** adaptado nativamente para la tablet **Canaima / ECS TR10RS1 (`baylake` / `TR10RS1_1`)** con **Kernel Linux 6.6 LTS** desde [`Evoiz2/kernel-tr10rs1-6.6`](https://github.com/Evoiz2/kernel-tr10rs1-6.6).

> **ADVERTENCIA:** Proyecto exclusivo para la tablet **Canaima / ECS TR10RS1 (`TR10RS1_1`)**. **No flashear en la TR10CS1** ni en otros modelos.

## Mejoras frente al antiguo TWRP 2.8.7.0 (KitKat / Kernel 3.10)

- **Núcleo TWRP `3.7.0_9-0` (`x86` Silvermont SSE4.2, sin AVX):** interfaz Material moderna (`landscape_hdpi` 16:10 nativo para `1280x800`), idioma **español por defecto**, `e2fsprogs` moderno compatible con particiones `ext4` de Android 8.1 y Android 11 (`metadata_csum`), `F2FS`, `exFAT` (nativo del kernel 6.6 + FUSE), `NTFS-3G` y `ADB Sideload` moderno.
- **Kernel Linux 6.6 LTS dedicado (`Evoiz2/kernel-tr10rs1-6.6`):**
  - **Táctil Goodix GT9271 y botones físicos:** ACPI SSDT temprano (`touch.aml`), firmware `goodix_9271_cfg.bin` embebido en `bzImage`, botón Power con debounce de 60 ms (`axp20x-pek`) y botones Volumen +/- (`soc_button_array` / `gpio-keys`).
  - **Pantalla `i915` (`1280x800`, `BGRA_8888`), brillo real y temperatura CPU:** `/sys/class/backlight/intel_backlight/brightness` (`0..100`) con parche `TR10RS1_PWM_LPSS_ZERO_OFF` y sensor térmico `soc_dts0`.
  - **Batería calibrada (`axp288_fuel_gauge`) y Watchdog ACPI `WDAT` / `iTCO_wdt` (`/sbin/watchdogd 20 50`):** impide reinicios de BIOS a los 60 segundos.
  - **USB ConfigFS (`ADB` + `MTP` vía `ffs.adb`/`ffs.mtp`) y USB-OTG Host (`xHCI`):** soporte completo para transferencia MTP por cable, pendrives OTG (`/usb_otg`), ratón y teclado USB.
  - **Mapeo dinámico `/dev/block/by-name/*`:** resuelve las 16 particiones GPT por `PARTNAME` (inmune a cambios de orden `mmcblk0/1/2` con MicroSD insertada) manteniendo compatibilidad con `TR10FMT1`/`TR10DATA`.
  - **`Reboot → Bootloader (Droidboot)` y `Reboot → Recovery` funcionales** gracias a la corrección UTF-16 NUL en `efibc`.
- **Verificación de tamaño estricta:** la compilación garantiza `twrp_recovery.img <= 24.0 MiB` (`25,165,824` bytes, límite exacto de la partición `/recovery` en GPT).
- **Instaladores corregidos (`INSTALAR_TWRP_WINDOWS.bat` y `INSTALAR_TWRP_LINUX.sh`):** resueltos los bugs de expansión de variables en Windows (`DisableDelayedExpansion`) y lectura de `getvar` que antes obligaban a usar `--yes --force`, y añadido modo `--recovery-only`.

## Agradecimientos

Un agradecimiento especial a **[PotatoCharge](https://github.com/PotatoCharge)** por hacer posible todo este proyecto gracias a su trabajo base en **[ROM-Android-6.0-TR10RS1](https://github.com/PotatoCharge/ROM-Android-6.0-TR10RS1)** y su TWRP original para la Canaima TR10RS1.

## Repositorios relacionados

- **Kernel 6.6 LTS para TR10RS1:** [Evoiz2/kernel-tr10rs1-6.6](https://github.com/Evoiz2/kernel-tr10rs1-6.6)
- **ROM Android 8.1 Go:** [Evoiz2/ROM-Android-8.1-Go-TR10RS1](https://github.com/Evoiz2/ROM-Android-8.1-Go-TR10RS1)
- **ROM Android 11 Go:** [Evoiz2/ROM-Android-11-Go-TR10RS1](https://github.com/Evoiz2/ROM-Android-11-Go-TR10RS1)
