# Pure field validation shared by live navigation and offline regression fixtures.
function Get-AdvancedDisplayFields3([string[]]$Names) {
    if(!@($Names|Where-Object {$_ -match '^Advanced display$'}).Count){throw 'Advanced Display heading missing; general Display is not accepted'}
    if(!@($Names|Where-Object {$_ -match '^Desktop mode$'}).Count -or !@($Names|Where-Object {$_ -match '^Active signal mode$'}).Count){throw 'Advanced Display desktop/signal labels are unavailable'}
    if(!@($Names|Where-Object {$_ -match '\d+\s*[x\u00D7]\s*\d+'}).Count -or !@($Names|Where-Object {$_ -match '\d+(?:\.\d+)?\s*Hz'}).Count){throw 'Advanced Display resolution or refresh values are unavailable'}
    if(!@($Names|Where-Object {$_ -match 'Display \d|Connected to|Internal Display'}).Count){throw 'Advanced Display selected display identity is unavailable'}
    (@($Names|Where-Object {$_ -match 'Display \d|Connected to|Internal Display|Desktop mode|Active signal mode|\d+\s*[x\u00D7]\s*\d+|\d+(\.\d+)?\s*Hz'}|Sort-Object -Unique) -join '|')
}

