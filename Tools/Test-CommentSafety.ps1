# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
.SYNOPSIS
  Looks at one new or edited comment on this repository and hides (folds) it when an account that has never
  contributed here tells readers to run a pasted command or to download a file.

.DESCRIPTION
  Run by .github/workflows/comment-safety.yml. It only ever HIDES: nothing is deleted, the comment stays readable
  to anyone who unfolds it, and a person with access can unhide it. Deleting, reporting and blocking stay manual.
  Each time it hides a comment it also adds the label "comment-hidden" to the issue and writes the issue number and
  the account name to the run's summary, so a person can look. The comment's own text is never written anywhere.

  The comment is read from the event file GitHub gives the job, never from a command line, so nothing a stranger
  typed is ever run or expanded.

.PARAMETER EventPath
  The event file (GITHUB_EVENT_PATH).
.PARAMETER DryRun
  Say what would be done, and do nothing.
.PARAMETER FunctionsOnly
  Only define the functions (for the test).
#>
param([string]$EventPath,[switch]$DryRun,[switch]$FunctionsOnly)
$ErrorActionPreference='Stop'

# Our own places: a link to them is never a reason.
$script:YumOwnLinkPattern='^https?://(github\.com/bmjsoftware/|raw\.githubusercontent\.com/bmjsoftware/|bmjsoftware\.github\.io(/|$))'
# File-sharing sites, link shorteners and paste sites.
$script:YumSharingHosts=@('mediafire.com','mega.nz','mega.io','bit.ly','tinyurl.com','t.co','is.gd','cutt.ly','rebrand.ly','shorturl.at','goo.su',
    'dropbox.com','dropboxusercontent.com','drive.google.com','docs.google.com','1drv.ms','onedrive.live.com','cdn.discordapp.com','media.discordapp.net',
    'gofile.io','pixeldrain.com','workupload.com','sendspace.com','catbox.moe','transfer.sh','we.tl','wetransfer.com','t.me','telegra.ph',
    'pastebin.com','rentry.co','rentry.org','hastebin.com','anonfiles.com','file.io','temp.sh','filebin.net')
# Files that run or unpack.
$script:YumFileLinkPattern='\.(zip|rar|7z|exe|msi|msix|ps1|psm1|bat|cmd|scr|iso|img|lnk|js|jse|vbs|vbe|wsf|hta|dll|jar|cab|com|pif|reg)$'
# Commands that fetch something from the web and run it, or hide what they run.
$script:YumCommandPatterns=@(
    '(?<![\w-])(iex|Invoke-Expression)(?![\w-])',
    '(?<![\w-])(irm|iwr|Invoke-RestMethod|Invoke-WebRequest|Start-BitsTransfer|curl(\.exe)?|wget(\.exe)?|bitsadmin(\.exe)?|certutil(\.exe)?)(?![\w-])[^\r\n]{0,200}https?://',
    'https?://[^\r\n]{0,200}\|\s*(iex|Invoke-Expression|sh|bash|zsh|cmd|powershell|pwsh)(?![\w-])',
    '(DownloadString|DownloadFile|DownloadData)\s*\(',
    '(?<![\w])-(e|ec|enc|encodedcommand)\s+[A-Za-z0-9+/=]{20,}',
    '(?<![\w-])(powershell|pwsh|cmd|mshta|msiexec|regsvr32|rundll32|wscript|cscript)(\.exe)?(?![\w-])[^\r\n]{0,160}https?://'
)

function Get-YumCommentRisk {
    # The reasons to hide a comment; none means leave it alone.
    param([string]$Body,[string]$AuthorAssociation)
    $reasons=New-Object System.Collections.Generic.List[string]
    # Anyone who has contributed here, or belongs here, is left alone.
    if(@('OWNER','MEMBER','COLLABORATOR','CONTRIBUTOR') -contains ([string]$AuthorAssociation).Trim().ToUpperInvariant()){ return @() }
    if([string]::IsNullOrWhiteSpace($Body)){ return @() }
    foreach($pattern in $script:YumCommandPatterns){
        if([regex]::IsMatch($Body,$pattern,[Text.RegularExpressions.RegexOptions]::IgnoreCase)){ $reasons.Add('a command to paste and run'); break }
    }
    $links=@([regex]::Matches($Body,'https?://[^\s<>"''`\)\]]+',[Text.RegularExpressions.RegexOptions]::IgnoreCase) | ForEach-Object { $_.Value.TrimEnd('.',',',';',':','!','?') })
    $outside=@($links | Where-Object { -not [regex]::IsMatch($_,$script:YumOwnLinkPattern,[Text.RegularExpressions.RegexOptions]::IgnoreCase) })
    foreach($link in $outside){
        $address=$null
        try{ $address=[uri]$link }catch{ continue }
        $hostName=([string]$address.Host).ToLowerInvariant()
        $shared=$false
        foreach($site in $script:YumSharingHosts){ if($hostName -eq $site -or $hostName.EndsWith('.' + $site)){ $shared=$true; break } }
        if($shared){ if(-not $reasons.Contains('a link to a file-sharing, short-link or paste site')){ $reasons.Add('a link to a file-sharing, short-link or paste site') }; continue }
        if([regex]::IsMatch(([string]$address.AbsolutePath),$script:YumFileLinkPattern,[Text.RegularExpressions.RegexOptions]::IgnoreCase)){
            if(-not $reasons.Contains('a link to a file that runs or unpacks')){ $reasons.Add('a link to a file that runs or unpacks') }
        }
    }
    if($outside.Count -gt 0 -and [regex]::IsMatch($Body,'pass(word|code)?\s*(is|:|=)\s*\S+',[Text.RegularExpressions.RegexOptions]::IgnoreCase)){ $reasons.Add('a link together with a password') }
    return $reasons.ToArray()
}

function Invoke-YumGitHubCall {
    # One call to GitHub with the job's own token. The token is read from the environment and never printed.
    param([string]$Method,[string]$Address,[string]$JsonBody)
    $headers=@{ Authorization=('Bearer ' + $env:GITHUB_TOKEN); Accept='application/vnd.github+json'; 'User-Agent'='yumram-comment-safety'; 'X-GitHub-Api-Version'='2022-11-28' }
    Invoke-RestMethod -Method $Method -Uri $Address -Headers $headers -Body $JsonBody -ContentType 'application/json'
}

function Invoke-YumCommentSafety {
    param([string]$EventPath,[switch]$DryRun)
    $ev=Get-Content -LiteralPath $EventPath -Raw | ConvertFrom-Json
    if($null -eq $ev.comment -or $null -eq $ev.issue){ 'Not a comment event: nothing to do.'; return }
    $account=[string]$ev.comment.user.login
    $number=[int]$ev.issue.number
    $reasons=@(Get-YumCommentRisk -Body ([string]$ev.comment.body) -AuthorAssociation ([string]$ev.comment.author_association))
    if($reasons.Count -eq 0){ ('Issue #{0}, comment by {1}: left alone.' -f $number,$account); return }
    $why=$reasons -join '; '
    if($DryRun){ ('Issue #{0}, comment by {1}: WOULD be hidden ({2}). Dry run: nothing done.' -f $number,$account,$why); return }
    if([string]::IsNullOrEmpty($env:GITHUB_TOKEN)){ throw 'No token for this job: nothing was hidden.' }
    $api=if($env:GITHUB_API_URL){ $env:GITHUB_API_URL }else{ 'https://api.github.com' }
    $graph=if($env:GITHUB_GRAPHQL_URL){ $env:GITHUB_GRAPHQL_URL }else{ 'https://api.github.com/graphql' }
    # Hide (fold) the comment. This is the only change made to it.
    $query='mutation($id:ID!){ minimizeComment(input:{subjectId:$id,classifier:SPAM}){ minimizedComment{ isMinimized } } }'
    $answer=Invoke-YumGitHubCall -Method Post -Address $graph -JsonBody (ConvertTo-Json -Compress @{ query=$query; variables=@{ id=[string]$ev.comment.node_id } })
    if($null -ne $answer.errors){ throw ('GitHub refused to hide the comment: ' + (($answer.errors | ForEach-Object { $_.message }) -join '; ')) }
    # Tell us: a label on the issue and a line in the run's summary.
    try{ [void](Invoke-YumGitHubCall -Method Post -Address ('{0}/repos/{1}/issues/{2}/labels' -f $api,[string]$ev.repository.full_name,$number) -JsonBody (ConvertTo-Json -Compress @{ labels=@('comment-hidden') })) }
    catch{ ('The label could not be added: ' + $_.Exception.Message) }
    $line=('Issue #{0}: a comment by **{1}** was hidden ({2}). Look at it: {3}' -f $number,$account,$why,[string]$ev.comment.html_url)
    if($env:GITHUB_STEP_SUMMARY){ Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Value $line -Encoding UTF8 }
    $line
}

if(-not $FunctionsOnly){
    if(-not $EventPath){ throw 'Give -EventPath <the event file>.' }
    Invoke-YumCommentSafety -EventPath $EventPath -DryRun:$DryRun
}
