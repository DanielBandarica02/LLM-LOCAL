@echo off
REM ---------------------------------------------------------------------------
REM Inkling 2 Mini en una RTX 5070 de 12 GB -- configuracion de 64K
REM Uso general: chat, con soporte de imagenes.
REM Ajusta las rutas y la clave de API antes de usarlo.
REM ---------------------------------------------------------------------------

"C:\llama-unsloth\llama-server.exe" ^
  -m "C:\models\inkling2\Inkling-2-Mini-Uncensored-AD-Q4_K.gguf" ^
  --mmproj "C:\models\inkling2\mmproj-Inkling-2-Mini-Uncensored-F16.gguf" ^
  -ngl 99 ^
  -ot "blk\.([0-5]|1[89]|2[0-3])\.ffn_.*_exps=CPU" ^
  -fa on ^
  -ctk q8_0 ^
  -ctv q8_0 ^
  -c 65536 ^
  -ub 128 ^
  -t 16 ^
  -n 32768 ^
  --parallel 1 ^
  --cache-ram 0 ^
  --no-reasoning-preserve ^
  --chat-template-kwargs "{\"reasoning_effort\":\"medium\"}" ^
  --temp 1.0 ^
  --top-p 0.95 ^
  --top-k 20 ^
  --jinja ^
  --api-key x ^
  --host 0.0.0.0 ^
  --port 8080

pause
