@echo off
REM ---------------------------------------------------------------------------
REM Qwen4-35B-A3B Cyber en una RTX 5070 de 12 GB
REM
REM Requiere llama.cpp b12969 o posterior: las anteriores fallan con
REM "unknown pre-tokenizer type: 'qwen4'".
REM
REM Solo se pasa el fichero 00001: el 00002 (tabla de n-gramas) se encuentra
REM solo mientras este en la misma carpeta.
REM ---------------------------------------------------------------------------

"C:\llama-qwen4\llama-server.exe" ^
  -m "C:\models\qwen4\Qwen4-35B-A3B-Cyber-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf" ^
  -ngl 99 ^
  --n-cpu-moe 16 ^
  -fa on ^
  -ctk q8_0 ^
  -ctv q8_0 ^
  -c 65536 ^
  -ub 512 ^
  -t 12 ^
  -n 32768 ^
  --parallel 1 ^
  --cache-ram 4096 ^
  --jinja ^
  --temp 1.0 ^
  --top-p 0.95 ^
  --top-k 20 ^
  --min-p 0 ^
  --alias qwen4 ^
  --api-key CAMBIA-ESTA-CLAVE ^
  --host 0.0.0.0 ^
  --port 8080

pause

REM ---------------------------------------------------------------------------
REM Ajuste del reparto
REM
REM  --n-cpu-moe N   manda a RAM los expertos de N de las 40 capas.
REM                  Cada capa ocupa 308 MiB de VRAM.
REM                  El suelo fisico a 64K ronda las 15 capas.
REM
REM   14 capas -> ~11.950 MiB usados, poco margen
REM   16 capas -> ~11.530 MiB usados, ~700 MiB libres   (este fichero)
REM   20 capas -> ~10.300 MiB usados, mas lento pero comodo
REM
REM  No bajes de 600 MiB libres: Windows derrama a memoria compartida
REM  sin dar ningun error y todo se ralentiza.
REM ---------------------------------------------------------------------------
