#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#include "fat.h"
#include "sdmmc.h"

static FILE *imagen;

int sdmmc_leer(uint32_t lba, uint32_t bloques, void *destino)
{
    if (fseek(imagen, (long)lba * SDMMC_BLOQUE, SEEK_SET) != 0)
        return -1;
    return fread(destino, SDMMC_BLOQUE, bloques, imagen) == bloques ? 0 : -1;
}

int main(int argc, char **argv)
{
    if (argc != 4) {
        fprintf(stderr, "uso: %s imagen resultado_esperado lba_esperado\n", argv[0]);
        return 2;
    }
    imagen = fopen(argv[1], "rb");
    if (!imagen) {
        perror(argv[1]);
        return 2;
    }
    int esperado = atoi(argv[2]);
    uint32_t lba_esperado = (uint32_t)strtoul(argv[3], NULL, 0);
    int resultado = fat_montar();
    uint32_t lba = resultado == FAT_OK ? fat_volumen()->inicio_particion : 0;
    printf("resultado=%d lba=%u etiqueta='%.11s'\n", resultado, lba,
           resultado == FAT_OK ? fat_volumen()->etiqueta : "");
    fclose(imagen);
    return resultado == esperado && lba == lba_esperado ? 0 : 1;
}
