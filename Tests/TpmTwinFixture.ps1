# Dot-source from a test. Builds a fake TeknoParrot GameProfiles folder (and, beside it, a fake Metadata.catalog.json) from the committed
# facts file Tests\TestData\teknochi-twin-facts.json: profile code, emulator type, game file name and Metadata game name of every TeknoChi
# profile and of every profile that shares a game file with one. Facts only, no copy of the real profiles.
function New-TpmTwinFixtureProfiles {
    param([Parameter(Mandatory)][string]$ProfilesDir, [switch]$NoMetadata, [string[]]$OnlyCodes = @())
    $facts = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'TestData\teknochi-twin-facts.json')) | ConvertFrom-Json
    New-Item -ItemType Directory -Path $ProfilesDir -Force | Out-Null
    $catalog = [ordered]@{}
    foreach ($row in @($facts.Profiles)) {
        if ($OnlyCodes.Count -gt 0 -and $OnlyCodes -notcontains [string]$row.Code) { continue }
        $xml = '<GameProfile><EmulatorType>{0}</EmulatorType><GamePath></GamePath><ExecutableName>{1}</ExecutableName></GameProfile>' -f [string]$row.EmulatorType, [System.Security.SecurityElement]::Escape([string]$row.ExecutableName)
        [System.IO.File]::WriteAllText((Join-Path $ProfilesDir ([string]$row.Code + '.xml')), $xml)
        $catalog[[string]$row.Code] = [ordered]@{ game_name = [string]$row.GameName }
    }
    if (-not $NoMetadata) { [System.IO.File]::WriteAllText((Join-Path (Split-Path -Parent $ProfilesDir) 'Metadata.catalog.json'), ($catalog | ConvertTo-Json -Depth 4)) }
}
