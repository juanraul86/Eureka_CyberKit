@echo off
rem Eureka_CyberKit - arranque de Windows PE
wpeinit
title Eureka_CyberKit (Windows PE)
set CK=
for %%d in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do if exist %%d:\Eureka_CyberKit\USB\WinPE\Menu-CyberKit.ps1 set CK=%%d:
if defined CK (
  powershell.exe -NoProfile -ExecutionPolicy Bypass -NoExit -File %CK%\Eureka_CyberKit\USB\WinPE\Menu-CyberKit.ps1
) else (
  powershell.exe -NoProfile -ExecutionPolicy Bypass -NoExit -File X:\CyberKit\Menu-CyberKit.ps1
)
