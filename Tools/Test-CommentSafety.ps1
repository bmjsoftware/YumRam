# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
.SYNOPSIS
  Looks at one new or edited comment, or one new or edited issue, on this repository. When it comes from an account
  that has never contributed here and carries a link that is not to our own pages, or command-like text, a comment
  is hidden (folded) and an issue is labelled for a look.

.DESCRIPTION
  Run by .github/workflows/comment-safety.yml. The rule leans toward hiding: a missed fake "fix" can cost a person
  their PC, a wrongly hidden comment costs one click and we undo it.

  For an account that has never contributed here, either of these is a reason:
    1. Any link that is not to our own pages (this repository's named pages, its Releases, our website) or to a
       picture attached through GitHub. With or without "https://" in front. A name that only looks like ours does
       not count: the address is taken apart first, and a link with "..", "%" or "@" in it is never ours.
    2. Command-like text anywhere, in a code block or not: download-and-run forms, a shell started with options,
       commands that change Windows' protection or start-up settings.
  Left alone: plain text, pictures attached through GitHub, and log or error text that holds no command and no link.

  What it does, and no more:
    - A comment is HIDDEN (folded). Nothing is deleted. Anyone can still unfold it, and GitHub's notification mail
      with the full text has already gone out to everyone watching the issue: hiding only makes the comment harder
      to follow by accident. Deleting, reporting and blocking stay manual.
    - An issue cannot be hidden, so it only gets the label "needs-a-look".
    - Each time, the run's summary names the issue number and the account, so a person can look. The text itself is
      never written anywhere.

  Limits, on purpose:
    - Only issue comments and issues are looked at. Review comments on a pull request's lines and discussions are not.
    - Anyone who belongs here or has had one change merged (GitHub's "contributor") is left alone for good.
    - A log that names another website, or a log attached as a file, is hidden until a person looks. The bug form
      asks for log lines to be pasted for that reason.

  The text is read from the event file GitHub gives the job, never from a command line, so nothing a stranger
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

# Our own pages on github.com: this repository's front page, issues, pull requests, releases, security pages, and
# files on the main branch. Not "raw", "commit" or a file at a commit id (GitHub can serve a stranger's commit
# there), and not build artifacts.
$script:YumOwnRepoPath='^/bmjsoftware/YumRam(/(issues|pull|pulls|releases|security)(/.*)?|/(blob|tree)/main(/.*)?)?/?$'
# A picture attached through GitHub.
$script:YumPicturePath='^/user-attachments/assets/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
$script:YumPictureHosts=@('user-images.githubusercontent.com','private-user-images.githubusercontent.com')
# Names that YUMRAM's own log and Windows' error texts write alone, with nothing after them: not links.
$script:YumPlainHostNames=@('github.com','api.github.com','raw.githubusercontent.com','objects.githubusercontent.com','codeload.github.com','release-assets.githubusercontent.com','bmjsoftware.github.io','engage.cloudflareclient.com')
# Endings that make a bare lower-case name (no "https://", nothing after it) a link. Short everyday words that are
# also endings (it, is, in, me, to, so, no, at, be, do) are left out: "it works.it failed" is a typing slip.
$script:YumBareEndings=@('com','net','org','io','co','ru','cn','xyz','top','site','online','info','biz','tk','ml','ga','cf','gq','gg','ly','app','dev','link','click',
    'shop','store','live','pro','club','tech','space','fun','icu','pw','ws','su','uk','de','fr','nl','eu','ca','au','br','jp','kr','moe','st','gd','nz','tv','fm','ai',
    'vip','cloud','host','website','page','lol','sbs','cfd','cyou','buzz','download','invalid','test')
$script:YumLinkTail='[^\s<>"''`\)\]]*'
$script:YumSchemeLink='\b[a-z][a-z0-9+.-]{1,15}://' + $script:YumLinkTail
$script:YumPathLink='(?<![\w\\/.@-])(?:(?:[a-z0-9-]+\.)+[a-z]{2,}|\d{1,3}(?:\.\d{1,3}){3})(?::\d{2,5})?/' + $script:YumLinkTail
$script:YumWwwLink='(?<![\w\\/.@-])www\.(?:[a-z0-9-]+\.)+[a-z]{2,}' + $script:YumLinkTail
$script:YumBareLink='(?<![\w\\/.@-])(?:[a-z0-9-]+\.)+(?:' + ($script:YumBareEndings -join '|') + ')(?![\w-]|\.\w)'
$script:YumDisguisedLink='[a-z0-9-]+\s*(\[\.\]|\(\.\)|\[dot\]|\(dot\))\s*[a-z]{2,}'
# Command-like text.
$script:YumCommandPatterns=@(
    '(?<![\w-])(iex|Invoke-Expression)(?![\w-])',
    '(?<![\w.-])(irm|iwr|Invoke-RestMethod|Invoke-WebRequest|Start-BitsTransfer|curl(\.exe)?|wget(\.exe)?|bitsadmin(\.exe)?|certutil(\.exe)?)[ \t]+[^\r\n]{0,200}?([a-z][a-z0-9+.-]*://|(?:[a-z0-9-]+\.)+[a-z]{2,}/|(?<=[ \t])-{1,2}[a-z])',
    '\|\s*(iex|Invoke-Expression|sh|bash|zsh|cmd|powershell|pwsh|python[23]?|node)(\.exe)?(?![\w-])',
    '(DownloadString|DownloadFile|DownloadData)\s*\(|Net\.WebClient|FromBase64String|\[scriptblock\]::Create',
    '(?<![\w])-(e|ec|enc|encodedcommand)\s+[A-Za-z0-9+/=]{20,}',
    '(?<![\w.\\/-])(powershell|pwsh|cmd|mshta|msiexec|regsvr32|rundll32|wscript|cscript|bash|sh|zsh)(\.exe)?[ \t]+[-/][a-z?]',
    '(?<![\w-])(Set-ExecutionPolicy|Add-MpPreference|Set-MpPreference)(?![\w-])',
    '(?<![\w.\\/-])(reg(\.exe)?[ \t]+(add|delete|import)|schtasks(\.exe)?[ \t]+/create|netsh[ \t]+advfirewall|bcdedit(\.exe)?[ \t]+/)',
    '&&\s*\S+\.(exe|bat|cmd|ps1|msi|scr|vbs)(?![\w-])'
)

function Get-YumTextLinks {
    # Every link in a text, with "https://" put in front of those written without it.
    param([string]$Text)
    $found=New-Object System.Collections.Generic.List[string]
    if([string]::IsNullOrWhiteSpace($Text)){ return $found.ToArray() }
    $any=[Text.RegularExpressions.RegexOptions]::IgnoreCase
    $ends=[char[]]@('.',',',';',':','!','?','*','_','~')
    $rest=$Text
    foreach($found1 in [regex]::Matches($rest,$script:YumSchemeLink,$any)){ $found.Add($found1.Value.TrimEnd($ends)) }
    $rest=[regex]::Replace($rest,$script:YumSchemeLink,' ',$any)
    foreach($pattern in $script:YumPathLink,$script:YumWwwLink){
        foreach($found1 in [regex]::Matches($rest,$pattern,$any)){ $found.Add('https://' + $found1.Value.TrimEnd($ends)) }
        $rest=[regex]::Replace($rest,$pattern,' ',$any)
    }
    # A bare name: lower case only, so "System.Net" in an error text is not taken for a website.
    foreach($found1 in [regex]::Matches($rest,$script:YumBareLink)){
        if($script:YumPlainHostNames -contains $found1.Value){ continue }
        $found.Add('https://' + $found1.Value)
    }
    return $found.ToArray()
}

function Test-YumAllowedLink {
    # True only for our own pages and for a picture attached through GitHub.
    param([string]$Link)
    if([string]::IsNullOrWhiteSpace($Link)){ return $false }
    if($Link.Contains('..') -or $Link.Contains('%') -or $Link.Contains('\') -or $Link.Contains('@')){ return $false }
    $address=$null
    if(-not [uri]::TryCreate($Link,[UriKind]::Absolute,[ref]$address)){ return $false }
    if(@('https','http') -notcontains $address.Scheme){ return $false }
    if(-not $address.IsDefaultPort -or -not [string]::IsNullOrEmpty($address.UserInfo)){ return $false }
    $hostName=([string]$address.Host).ToLowerInvariant()
    $path=[string]$address.AbsolutePath
    $any=[Text.RegularExpressions.RegexOptions]::IgnoreCase
    if($hostName -eq 'bmjsoftware.github.io'){ return $true }
    if($hostName -eq 'github.com'){ return ([regex]::IsMatch($path,$script:YumOwnRepoPath,$any) -or [regex]::IsMatch($path,$script:YumPicturePath,$any)) }
    if($script:YumPictureHosts -contains $hostName){ return [regex]::IsMatch($path,'\.(png|jpe?g|gif|webp)$',$any) }
    return $false
}

function Get-YumCommentRisk {
    # The reasons to hide a comment (or to label an issue); none means leave it alone.
    param([string]$Body,[string]$AuthorAssociation)
    # Anyone who belongs here, or has had a change merged here, is left alone.
    if(@('OWNER','MEMBER','COLLABORATOR','CONTRIBUTOR') -contains ([string]$AuthorAssociation).Trim().ToUpperInvariant()){ return @() }
    if([string]::IsNullOrWhiteSpace($Body)){ return @() }
    $reasons=New-Object System.Collections.Generic.List[string]
    $any=[Text.RegularExpressions.RegexOptions]::IgnoreCase
    foreach($link in (Get-YumTextLinks -Text $Body)){
        if(-not (Test-YumAllowedLink -Link $link)){ $reasons.Add('a link that is not to our own pages'); break }
    }
    if([regex]::IsMatch($Body,$script:YumDisguisedLink,$any)){ $reasons.Add('a disguised link') }
    foreach($pattern in $script:YumCommandPatterns){
        if([regex]::IsMatch($Body,$pattern,$any)){ $reasons.Add('command-like text'); break }
    }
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
    if($null -eq $ev.issue){ 'Not a comment or an issue: nothing to do.'; return }
    $number=[int]$ev.issue.number
    $isComment=($null -ne $ev.comment)
    if($isComment){
        $what='comment'; $account=[string]$ev.comment.user.login; $where=[string]$ev.comment.html_url
        $reasons=@(Get-YumCommentRisk -Body ([string]$ev.comment.body) -AuthorAssociation ([string]$ev.comment.author_association))
    }else{
        # A new or edited issue: its title and its text, looked at the same way.
        $what='issue'; $account=[string]$ev.issue.user.login; $where=[string]$ev.issue.html_url
        $reasons=@(Get-YumCommentRisk -Body (([string]$ev.issue.title) + "`n" + ([string]$ev.issue.body)) -AuthorAssociation ([string]$ev.issue.author_association))
    }
    if($reasons.Count -eq 0){ ('Issue #{0}, {1} by {2}: left alone.' -f $number,$what,$account); return }
    $why=$reasons -join '; '
    $doing=if($isComment){ 'hidden' }else{ 'labelled for a look' }
    if($DryRun){ ('Issue #{0}, {1} by {2}: WOULD be {3} ({4}). Dry run: nothing done.' -f $number,$what,$account,$doing,$why); return }
    if([string]::IsNullOrEmpty($env:GITHUB_TOKEN)){ throw 'No token for this job: nothing was hidden or labelled.' }
    $api=if($env:GITHUB_API_URL){ $env:GITHUB_API_URL }else{ 'https://api.github.com' }
    $graph=if($env:GITHUB_GRAPHQL_URL){ $env:GITHUB_GRAPHQL_URL }else{ 'https://api.github.com/graphql' }
    $label='needs-a-look'
    if($isComment){
        # Hide (fold) the comment. This is the only change made to it.
        $label='comment-hidden'
        $query='mutation($id:ID!){ minimizeComment(input:{subjectId:$id,classifier:SPAM}){ minimizedComment{ isMinimized } } }'
        $answer=Invoke-YumGitHubCall -Method Post -Address $graph -JsonBody (ConvertTo-Json -Compress @{ query=$query; variables=@{ id=[string]$ev.comment.node_id } })
        if($null -ne $answer.errors){ throw ('GitHub refused to hide the comment: ' + (($answer.errors | ForEach-Object { $_.message }) -join '; ')) }
    }
    # Tell us: a label on the issue and a line in the run's summary.
    $labelled=$true
    try{ [void](Invoke-YumGitHubCall -Method Post -Address ('{0}/repos/{1}/issues/{2}/labels' -f $api,[string]$ev.repository.full_name,$number) -JsonBody (ConvertTo-Json -Compress @{ labels=@($label) })) }
    catch{ $labelled=$false; ('The label could not be added: ' + $_.Exception.Message) }
    if(-not $isComment -and -not $labelled){ throw 'The issue could not be labelled: nothing was done.' }
    $line=('Issue #{0} by **{1}** was labelled for a look ({2}); an issue cannot be hidden. Look at it: {3}' -f $number,$account,$why,$where)
    if($isComment){ $line=('Issue #{0}: a comment by **{1}** was hidden ({2}). Look at it: {3}' -f $number,$account,$why,$where) }
    if($env:GITHUB_STEP_SUMMARY){ Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Value $line -Encoding UTF8 }
    $line
}

if(-not $FunctionsOnly){
    if(-not $EventPath){ throw 'Give -EventPath <the event file>.' }
    Invoke-YumCommentSafety -EventPath $EventPath -DryRun:$DryRun
}
