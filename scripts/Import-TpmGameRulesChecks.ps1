<#
Owner tools only. Dot-sourced by Sign-TpmGameData.ps1 and New-TpmGameDataFile.ps1 (never run on its own): it loads TPM's own checking functions, the size limits and the
built-in public key from the manager script WITHOUT running it, so the owner tools and TeknoParrot Manager use one copy of the rules.
The caller sets $ManagerScriptPath first. This leaves $embeddedKey set (empty when no key is built in yet).
#>
$tokens = $null; $parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path -LiteralPath $ManagerScriptPath).Path, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count -gt 0) { throw 'The manager script could not be parsed.' }
$wanted = @('Test-TpmGameRulesSignature', 'Test-TpmGameRulesDocument', 'Test-TpmGameRulesTypesDocument', 'Test-TpmPlainFolderName',
    'Test-TpmGameRulesSupportDocument', 'Get-TpmGameRulesSupportSpec', 'Get-TpmGameRulesSupportProblem', 'Get-TpmGameRulesBuiltInRecipes', 'Test-TpmGameRulesShape', 'Test-TpmGameRulesLeaf')
$functionText = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $wanted }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n"
if ([regex]::Matches($functionText, '(?m)^function ').Count -ne $wanted.Count) { throw 'The game-rules checking functions were not found in the manager script.' }
. ([scriptblock]::Create($functionText))
$assignments = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -in @('$TpmGameRulesPublicKeyXml', '$TpmGameRulesMaxBytes', '$TpmGameRulesTypesMaxBytes') }, $true))
$script:TpmGameRulesMaxBytes = 0
$script:TpmGameRulesTypesMaxBytes = 0
$embeddedKey = ''
foreach ($assignment in $assignments) {
    # Only a plain number or plain text is taken, straight from the syntax tree. Nothing from the manager script is run to get these three values.
    if ($assignment.Right -isnot [System.Management.Automation.Language.CommandExpressionAst] -or $assignment.Right.Expression -isnot [System.Management.Automation.Language.ConstantExpressionAst]) {
        throw ('{0} in the manager script is not a plain number or text.' -f $assignment.Left.Extent.Text)
    }
    $plain = $assignment.Right.Expression.Value
    if ($assignment.Left.Extent.Text -eq '$TpmGameRulesMaxBytes') { $script:TpmGameRulesMaxBytes = [int]$plain }
    elseif ($assignment.Left.Extent.Text -eq '$TpmGameRulesTypesMaxBytes') { $script:TpmGameRulesTypesMaxBytes = [int]$plain }
    else { $embeddedKey = [string]$plain }
}
if ($script:TpmGameRulesMaxBytes -le 0 -or $script:TpmGameRulesTypesMaxBytes -le 0) { throw 'The size limit was not found in the manager script.' }
