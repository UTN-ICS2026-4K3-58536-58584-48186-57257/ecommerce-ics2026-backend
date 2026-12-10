# TP5-02 — Cobertura de líneas (Coverlet) vs. Coverage compuesta (fórmula SonarCloud)
#
# Uso (desde la raíz del repo, en PowerShell):
#   ./scripts/coverage-report.ps1
#
# Qué hace:
#   1. Corre todos los tests con Coverlet en formato OpenCover (coverlet.runsettings).
#   2. Une los reportes de UnitTests e IntegrationTests con ReportGenerator.
#   3. Calcula por clase y en total:
#        Line Coverage   = Líneas cubiertas / Líneas cubribles
#        Branch Coverage = Ramas cubiertas / Ramas totales
#        Coverage (Sonar)= (Líneas cubiertas + Condiciones cubiertas) / (Líneas + Condiciones)
#   4. Deja todo en ./coverage-report (HTML navegable + coverage-tp5.csv).
#
# El valor oficial para el informe es el que muestra SonarCloud; este script sirve
# para explicar la discrepancia y encontrar las clases con menos ramas probadas.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$outDir = Join-Path $root 'coverage-report'
Remove-Item -Recurse -Force -ErrorAction SilentlyContinue (Join-Path $root 'tests/*/TestResults'), $outDir

Write-Host '==> Ejecutando tests con cobertura (OpenCover)...' -ForegroundColor Cyan
dotnet test --collect:"XPlat Code Coverage" --settings coverlet.runsettings
if ($LASTEXITCODE -ne 0) { throw 'Fallaron los tests: corregir antes de medir cobertura.' }

Write-Host '==> Instalando/actualizando ReportGenerator...' -ForegroundColor Cyan
dotnet tool update --global dotnet-reportgenerator-globaltool | Out-Null
$env:PATH = "$env:PATH;$env:USERPROFILE\.dotnet\tools;$env:HOME/.dotnet/tools"

Write-Host '==> Generando reporte combinado...' -ForegroundColor Cyan
reportgenerator `
  -reports:"tests/**/TestResults/**/coverage.opencover.xml" `
  -targetdir:"$outDir" `
  -reporttypes:"Html;XmlSummary;TextSummary" `
  -assemblyfilters:"-*Tests*" `
  -classfilters:"-*.Migrations.*"
if ($LASTEXITCODE -ne 0) { throw 'ReportGenerator falló.' }

[xml]$summary = Get-Content (Join-Path $outDir 'Summary.xml')

function Get-Pct([double]$num, [double]$den) {
  if ($den -eq 0) { return $null }
  return [math]::Round(100 * $num / $den, 1)
}

$rows = foreach ($asm in $summary.CoverageReport.Coverage.Assembly) {
  foreach ($cls in $asm.Class) {
    $cl = [double]$cls.coveredlines;    $tl = [double]$cls.coverablelines
    $cb = [double]$cls.coveredbranches; $tb = [double]$cls.totalbranches
    [pscustomobject]@{
      Ensamblado       = $asm.name
      Clase            = $cls.name
      LineasCubiertas  = $cl
      LineasTotales    = $tl
      RamasCubiertas   = $cb
      RamasTotales     = $tb
      'Linea%'         = Get-Pct $cl $tl
      'Rama%'          = Get-Pct $cb $tb
      'Compuesta%'     = Get-Pct ($cl + $cb) ($tl + $tb)
    }
  }
}

$csv = Join-Path $outDir 'coverage-tp5.csv'
$rows | Sort-Object 'Rama%' | Export-Csv -NoTypeInformation -Encoding UTF8 $csv

$cl = ($rows | Measure-Object LineasCubiertas -Sum).Sum
$tl = ($rows | Measure-Object LineasTotales   -Sum).Sum
$cb = ($rows | Measure-Object RamasCubiertas  -Sum).Sum
$tb = ($rows | Measure-Object RamasTotales    -Sum).Sum

Write-Host ''
Write-Host '================ RESUMEN TP5-02 ================' -ForegroundColor Green
Write-Host ("Line Coverage (Coverlet)      : {0}%  ({1}/{2} líneas)" -f (Get-Pct $cl $tl), $cl, $tl)
Write-Host ("Branch Coverage               : {0}%  ({1}/{2} ramas)"  -f (Get-Pct $cb $tb), $cb, $tb)
Write-Host ("Coverage compuesta (Sonar)    : {0}%  (({1}+{2})/({3}+{4}))" -f (Get-Pct ($cl + $cb) ($tl + $tb)), $cl, $cb, $tl, $tb)
Write-Host ''
Write-Host 'Servicios críticos (umbral 70%):' -ForegroundColor Green
$rows | Where-Object { $_.Clase -match 'Service$|Controller$|Middleware$' } |
  Sort-Object 'Compuesta%' |
  Select-Object Clase, 'Linea%', 'Rama%', 'Compuesta%',
    @{ n = 'Cumple70'; e = { if ($_.'Compuesta%' -ge 70) { 'SI' } else { 'NO' } } } |
  Format-Table -AutoSize

Write-Host "CSV completo: $csv"
Write-Host "Reporte HTML: $(Join-Path $outDir 'index.html')"
