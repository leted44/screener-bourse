@echo off
title StockScreener - Synchronisation des donnees
color 0B

echo.
echo  ==========================================================
echo   StockScreener MVP - Synchronisation Supabase
echo  ==========================================================
echo.
echo  Choisissez le mode de synchronisation :
echo.
echo   [1] Sync complete  (Prix + Fondamentaux P/E / Marges)   ~15s
echo   [2] Prix seulement (plus rapide)                         ~5s
echo.
set /p choix=" Votre choix (1 ou 2) : "

if "%choix%"=="1" (
  echo.
  echo  Lancement sync complete...
  echo.
  powershell -ExecutionPolicy Bypass -File "%~dp0sync-market-data.ps1"
) else if "%choix%"=="2" (
  echo.
  echo  Lancement sync prix uniquement...
  echo.
  powershell -ExecutionPolicy Bypass -File "%~dp0sync-market-data.ps1" -QuoteOnly
) else (
  echo.
  echo  Choix invalide. Relancez le script.
)

echo.
echo  Appuyez sur une touche pour fermer...
pause > nul
