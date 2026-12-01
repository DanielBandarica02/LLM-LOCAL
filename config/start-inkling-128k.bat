@echo off
REM ---------------------------------------------------------------------------
REM Inkling 2 Mini en una RTX 5070 de 12 GB -- configuracion de 128K
REM Para agentes autonomos: el doble de contexto a cambio de un 22% de velocidad.
REM Sin mmproj: no procesa imagenes, y esos ~640 MB son los que hacen que quepa.
REM ---------------------------------------------------------------------------

"C:\llama-unsloth\llama-server.exe" ^
  -m "C:\models\inkling2\Inkling-2-Mini-Uncensored-AD-Q4_K.gguf" ^
  -ngl 99 ^
  -ot "blk\.([0-6]|1[7-9]|2[0-3])\.ffn_.*_exps=CPU" ^
  -fa on ^
  -ctk q8_0 ^
  -ctv q8_0 ^
  -c 131072 ^
  -ub 64 ^
  -t 12 ^
  -n 32768 ^
  --parallel 1 ^
  --cache-ram 0 ^
  --no-reasoning-preserve ^
  --chat-template-kwargs "{\"reasoning_effort\":\"medium\"}" ^
  --temp 1.0 ^
  --top-p 0.95 ^
  --top-k 20 ^
  --jinja ^
  --alias inkling2 ^
  --api-key CAMBIA-ESTA-CLAVE ^
  --host 0.0.0.0 ^
  --port 8080

pause
