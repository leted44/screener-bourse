@echo off
title StockScreener - Serveur local
color 0A

echo.
echo  ==========================================================
echo   StockScreener MVP - Demarrage du serveur
echo  ==========================================================
echo.

:: Verifier si Node.js est installe
where node >nul 2>&1
if %errorlevel% neq 0 (
  echo  ERREUR : Node.js n'est pas installe ou pas dans le PATH.
  echo  Telechargez-le sur https://nodejs.org
  pause
  exit /b 1
)

:: Verifier si le port 8080 est deja utilise
netstat -ano | findstr ":8080" >nul 2>&1
if %errorlevel% equ 0 (
  echo  Le serveur est deja en cours d'execution sur le port 8080.
  echo.
  echo  Ouverture du navigateur...
  start http://localhost:8080
  echo.
  pause
  exit /b 0
)

echo  Demarrage du serveur sur http://localhost:8080
echo  (Laissez cette fenetre ouverte tant que vous utilisez le screener)
echo.
echo  ----------------------------------------------------------

:: Lancer le serveur et ouvrir le navigateur apres 2s
start /b "" cmd /c "timeout /t 2 /nobreak >nul && start http://localhost:8080"
node "%~dp0server.js"

echo.
echo  Serveur arrete.
pause
