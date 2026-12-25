#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.15: Windows bloat - preinstalled apps and Windows ad/suggestion/AI settings, all reversible.
#
# Research (Docs/AUDIT-AND-RESEARCH-2026-11.md): modelled on the safety lists of Win11Debloat (MIT,
# Config/Apps.json "SelectedByDefault"/"unsafe") and winutil's undo model (MIT, config/tweaks.json
# "OriginalValue"). No code was copied; package and registry names are public facts.
#
# Rules:
#   - Apps: only packages in $script:YumBloatApps are ever offered. Store, Edge, Terminal, Photos, Calculator,
#     Notepad, Paint, Xbox Identity, App Installer, frameworks and non-removable packages never are.
#     Removal = Remove-AppxPackage for you (no admin). As administrator you can also de-provision it so new
#     user accounts do not get it. Every removal is recorded; "Get it back" opens its Microsoft Store page.
#   - Settings: documented per-user values (and a few machine policies that need administrator). Before a
#     change YUMRAM saves the exact original value (or that it did not exist) in windows-bloat-undo.json;
#     Undo puts that back. Nothing else in Windows is touched: no services, no Windows Update, no Defender.

$script:YumBloatNever=@('Microsoft.WindowsStore','Microsoft.StorePurchaseApp','Microsoft.DesktopAppInstaller','Microsoft.MicrosoftEdge*','Microsoft.Edge*','Microsoft.WindowsTerminal','Microsoft.Windows.Photos','Microsoft.WindowsCalculator','Microsoft.WindowsNotepad','Microsoft.Paint','Microsoft.XboxIdentityProvider','Microsoft.SecHealthUI','Microsoft.VCLibs*','Microsoft.NET.*','Microsoft.UI.Xaml*','Microsoft.WindowsAppRuntime*','Microsoft.Services.Store.Engagement','Microsoft.HEIFImageExtension','Microsoft.WebMediaExtensions','Microsoft.VP9VideoExtensions','Microsoft.WebpImageExtension','Microsoft.ZuneMusic','Microsoft.ScreenSketch','Microsoft.WindowsCamera','Microsoft.AV1VideoExtension','Microsoft.HEVCVideoExtension','Microsoft.RawImageExtension')

# Suggest: 'Remove' = nearly nobody needs it; 'Your call' = some people use it.
# Own (5.29.3, Q-058): what of yours the app keeps in its own folder. Windows deletes that folder together with the app.
$script:YumBloatApps=@(
    @{Id='Microsoft.BingNews';Name='Microsoft News';Suggest='Remove';Why='News feed app. The same news is on the web and in Edge.'}
    @{Id='Microsoft.BingWeather';Own='your saved places';Name='Weather';Suggest='Your call';Why='Weather app. Keep it if you use it; the weather is also on the web.'}
    @{Id='Microsoft.BingSports';Name='Sports';Suggest='Remove';Why='Sports news app.'}
    @{Id='Microsoft.BingFinance';Own='your watchlist';Name='Money';Suggest='Remove';Why='Finance news app (discontinued by Microsoft).'}
    @{Id='Microsoft.BingTravel';Name='Travel';Suggest='Remove';Why='Travel app (discontinued by Microsoft).'}
    @{Id='Microsoft.BingFoodAndDrink';Own='your saved recipes and shopping lists';Name='Food & Drink';Suggest='Remove';Why='Recipes app (discontinued by Microsoft).'}
    @{Id='Microsoft.BingHealthAndFitness';Own='your diary and results';Name='Health & Fitness';Suggest='Remove';Why='Health app (discontinued by Microsoft).'}
    @{Id='Clipchamp.Clipchamp';Own='video projects and recordings that are not backed up online';Name='Clipchamp';Suggest='Remove';Why='Online video editor that comes preinstalled. Keep it only if you edit videos with it.'}
    @{Id='Microsoft.MicrosoftSolitaireCollection';Own='your game progress, unless you sign in to it';Name='Solitaire Collection';Suggest='Remove';Why='Card games with ads.'}
    @{Id='Microsoft.MicrosoftOfficeHub';Name='Microsoft 365 (Office) hub';Suggest='Remove';Why='Launcher that advertises Microsoft 365. Removing it does not remove Word, Excel or other Office apps.'}
    @{Id='Microsoft.Getstarted';Name='Tips';Suggest='Remove';Why='Windows tips app.'}
    @{Id='Microsoft.WindowsFeedbackHub';Name='Feedback Hub';Suggest='Remove';Why='Sends feedback to Microsoft. Only useful if you report Windows problems.'}
    @{Id='Microsoft.People';Own='contacts that are not in an online account';Name='People';Suggest='Remove';Why='Old contacts app.'}
    @{Id='Microsoft.SkypeApp';Own='chats and files that were kept on this PC';Name='Skype';Suggest='Remove';Why='Skype was shut down by Microsoft in 2025.'}
    @{Id='Microsoft.MixedReality.Portal';Name='Mixed Reality Portal';Suggest='Remove';Why='Only for Windows Mixed Reality headsets (discontinued).'}
    @{Id='Microsoft.549981C3F5F10';Name='Cortana';Suggest='Remove';Why='Cortana was retired by Microsoft.'}
    @{Id='Microsoft.Windows.DevHome';Name='Dev Home';Suggest='Remove';Why='Developer dashboard (retired by Microsoft).'}
    @{Id='MicrosoftTeams';Own='files and settings it kept on this PC';Name='Teams (personal)';Suggest='Remove';Why='Personal Teams chat. Work or school Teams is a separate app and is not touched.'}
    @{Id='MSTeams';Own='files and settings it kept on this PC';Name='Teams';Suggest='Your call';Why='Microsoft Teams. Keep it if you use Teams for work or school.'}
    @{Id='Microsoft.MicrosoftJournal';Own='your journals';Name='Journal';Suggest='Remove';Why='Pen note-taking app.'}
    @{Id='Microsoft.PowerAutomateDesktop';Own='automations that are not saved online';Name='Power Automate';Suggest='Your call';Why='Automation tool. Keep it if you build automations.'}
    @{Id='Microsoft.Todos';Own='tasks that have not reached your account yet';Name='Microsoft To Do';Suggest='Your call';Why='To-do list app.'}
    @{Id='Microsoft.WindowsMaps';Own='your saved places and downloaded maps';Name='Maps';Suggest='Your call';Why='Maps app (Microsoft is retiring it).'}
    @{Id='Microsoft.ZuneVideo';Name='Films & TV';Suggest='Your call';Why='Video store/player. Media Player still plays your videos.'}
    @{Id='Microsoft.Copilot';Name='Copilot';Suggest='Your call';Why='Microsoft''s AI assistant app.'}
    @{Id='Microsoft.OutlookForWindows';Own='mail and drafts that have not been sent or synced yet';Name='Outlook (new)';Suggest='Your call';Why='New Outlook mail app. Keep it if you read mail in it.'}
    @{Id='microsoft.windowscommunicationsapps';Own='mail, drafts and appointments that are only on this PC';Name='Mail and Calendar (old)';Suggest='Remove';Why='Old Mail and Calendar, retired by Microsoft in favour of the new Outlook.'}
    @{Id='Microsoft.GamingApp';Name='Xbox';Suggest='Your call';Why='Xbox app (Game Pass, PC game store). Keep it if you play Game Pass or Xbox PC games.'}
    @{Id='Microsoft.XboxGamingOverlay';Name='Game Bar';Suggest='Your call';Why='Win+G overlay for recording and performance stats. Keep it if you record games.'}
    @{Id='Microsoft.YourPhone';Name='Phone Link';Suggest='Your call';Why='Connects an Android phone or iPhone to the PC.'}
    @{Id='Microsoft.MicrosoftStickyNotes';Own='your notes, unless they are synced with a Microsoft account';Name='Sticky Notes';Suggest='Your call';Why='Desktop notes.'}
    @{Id='MicrosoftCorporationII.QuickAssist';Name='Quick Assist';Suggest='Your call';Why='Remote help tool. Scammers often ask people to open it; keep it only if you use it with someone you trust.'}
    @{Id='Microsoft.WindowsSoundRecorder';Own='recordings an older version kept inside the app';Name='Sound Recorder';Suggest='Your call';Why='Voice recorder.'}
    @{Id='MicrosoftCorporationII.MicrosoftFamily';Name='Microsoft Family';Suggest='Your call';Why='Parental controls app.'}
    @{Id='*CandyCrush*';Own='your game progress';Name='Candy Crush';Suggest='Remove';Why='Promoted game installed by Windows.'}
    @{Id='*BubbleWitch*';Own='your game progress';Name='Bubble Witch';Suggest='Remove';Why='Promoted game installed by Windows.'}
    @{Id='*MarchofEmpires*';Own='your game progress';Name='March of Empires';Suggest='Remove';Why='Promoted game installed by Windows.'}
    @{Id='*Disney*';Name='Disney+';Suggest='Your call';Why='Promoted app. Keep it if you watch Disney+ in it.'}
    @{Id='*TikTok*';Name='TikTok';Suggest='Your call';Why='Promoted app.'}
    @{Id='*Instagram*';Name='Instagram';Suggest='Your call';Why='Promoted app.'}
    @{Id='*Facebook*';Name='Facebook';Suggest='Your call';Why='Promoted app.'}
    @{Id='*Twitter*';Name='Twitter / X';Suggest='Your call';Why='Promoted app.'}
    @{Id='*LinkedInforWindows*';Name='LinkedIn';Suggest='Your call';Why='Promoted app.'}
    @{Id='*Duolingo*';Name='Duolingo';Suggest='Your call';Why='Promoted app.'}
    @{Id='*AmazonPrimeVideo*';Name='Prime Video';Suggest='Your call';Why='Promoted app.'}
    @{Id='*king.com*';Own='your game progress';Name='King games';Suggest='Remove';Why='Promoted game installed by Windows.'}
    # 5.18.0 research (Win11Debloat app list, WinUtil): more preinstalled and promoted apps. Paint (Microsoft.Paint),
    # Media Player, Photos, Camera and the codecs stay on the never-remove list.
    @{Id='Microsoft.BingSearch';Name='Bing Search';Suggest='Remove';Why='Bing app Windows 11 added in 2024; Start search and your browser work without it.'}
    @{Id='Microsoft.BingTranslator';Name='Translator';Suggest='Your call';Why='Bing translation app.'}
    @{Id='Microsoft.MSPaint';Own='3D projects you made in it';Name='Paint 3D';Suggest='Remove';Why='Paint 3D (retired by Microsoft). The normal Paint app is a different app and is kept.'}
    @{Id='Microsoft.Microsoft3DViewer';Name='3D Viewer';Suggest='Remove';Why='Views 3D models (retired by Microsoft).'}
    @{Id='Microsoft.Print3D';Name='Print 3D';Suggest='Remove';Why='3D printing app (retired by Microsoft).'}
    @{Id='Microsoft.Office.OneNote';Own='notes that have not been synced yet';Name='OneNote for Windows 10';Suggest='Remove';Why='The old OneNote app Microsoft retired. The OneNote in Microsoft 365 is a separate program and is not touched.'}
    @{Id='Microsoft.Messaging';Own='your messages';Name='Messaging';Suggest='Remove';Why='Old SMS app (retired).'}
    @{Id='Microsoft.OneConnect';Name='Mobile Plans';Suggest='Remove';Why='Sells mobile data plans; only for PCs with a SIM card.'}
    @{Id='Microsoft.Wallet';Own='cards and passes you saved in it';Name='Microsoft Pay / Wallet';Suggest='Remove';Why='Old payment app (retired).'}
    @{Id='Microsoft.Whiteboard';Own='boards that are not synced';Name='Whiteboard';Suggest='Your call';Why='Drawing board for meetings and touch screens.'}
    @{Id='Microsoft.WindowsAlarms';Own='your alarms and timers';Name='Clock';Suggest='Your call';Why='Alarms, timers and focus sessions. Keep it if you use alarms.'}
    @{Id='Microsoft.Windows.Ai.Copilot.Provider';Name='Copilot provider';Suggest='Your call';Why='Part of Copilot. Remove it together with the Copilot app if you do not use Copilot.'}
    @{Id='MicrosoftWindows.CrossDevice';Name='Cross Device Experience Host';Suggest='Your call';Why='Links an Android phone to File Explorer and Start. Keep it if you use Phone Link.'}
    @{Id='Microsoft.MicrosoftPCManager';Name='Microsoft PC Manager';Suggest='Your call';Why='Microsoft''s own cleaner - YUMRAM does the same jobs.'}
    @{Id='*AdobePhotoshopExpress*';Own='pictures you have not exported yet';Name='Photoshop Express';Suggest='Your call';Why='Promoted app.'}
    @{Id='*SpotifyAB.SpotifyMusic*';Name='Spotify';Suggest='Your call';Why='Promoted app. Keep it if you listen to Spotify in it.'}
    @{Id='*Netflix*';Name='Netflix';Suggest='Your call';Why='Promoted app.'}
    @{Id='*Hulu*';Name='Hulu';Suggest='Your call';Why='Promoted app.'}
    @{Id='*PandoraMedia*';Name='Pandora';Suggest='Your call';Why='Promoted app.'}
    @{Id='*Shazam*';Name='Shazam';Suggest='Your call';Why='Promoted app.'}
    @{Id='*Flipboard*';Name='Flipboard';Suggest='Remove';Why='Promoted news app.'}
    @{Id='*Asphalt*';Own='your game progress';Name='Asphalt (game)';Suggest='Remove';Why='Promoted game installed by Windows.'}
    @{Id='*RoyalRevolt*';Own='your game progress';Name='Royal Revolt (game)';Suggest='Remove';Why='Promoted game installed by Windows.'}
    @{Id='*HiddenCity*';Own='your game progress';Name='Hidden City (game)';Suggest='Remove';Why='Promoted game installed by Windows.'}
    @{Id='*FarmVille*';Own='your game progress';Name='FarmVille (game)';Suggest='Remove';Why='Promoted game installed by Windows.'}
    @{Id='*SlingTV*';Name='Sling TV';Suggest='Your call';Why='Promoted app.'}
    @{Id='*ACGMediaPlayer*';Name='ACG Media Player';Suggest='Remove';Why='Promoted app installed by Windows.'}
    @{Id='*ActiproSoftware*';Name='Actipro promo app';Suggest='Remove';Why='Promoted app installed by Windows.'}
)

# Settings. Scope 'User' = HKCU, no administrator. 'Machine' = HKLM policy, needs administrator.
# Each value: Path (under the hive), Name, Value (DWORD). 'Off' state = these values.
$script:YumBloatTweaks=@(
    @{Id='StartSuggestions';Name='Suggested apps and promotions in Start';Scope='User';Suggest='Recommended';When='Next time you open Start';Why='Stops "suggested" apps and promotions in Start and the tips in its Recommended section.';Values=@(
        @{Path='Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';Name='SystemPaneSuggestionsEnabled';Value=0}
        @{Path='Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';Name='SubscribedContent-338388Enabled';Value=0}
        @{Path='Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced';Name='Start_IrisRecommendations';Value=0})}
    @{Id='SilentAppInstalls';Name='Windows installing promoted apps by itself';Scope='User';Suggest='Recommended';When='From now on';Why='Stops Windows from quietly installing promoted apps and games (Candy Crush and the like) for you.';Values=@(
        @{Path='Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';Name='SilentInstalledAppsEnabled';Value=0}
        @{Path='Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';Name='PreInstalledAppsEnabled';Value=0}
        @{Path='Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';Name='OemPreInstalledAppsEnabled';Value=0})}
    @{Id='TipsNotifications';Name='Tips, "welcome" and "finish setting up" nags';Scope='User';Suggest='Recommended';When='From now on';Why='Stops Windows tip notifications, the "welcome experience" after updates and the "let''s finish setting up your device" screen.';Values=@(
        @{Path='Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';Name='SubscribedContent-338389Enabled';Value=0}
        @{Path='Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';Name='SoftLandingEnabled';Value=0}
        @{Path='Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';Name='SubscribedContent-310093Enabled';Value=0}
        @{Path='Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement';Name='ScoobeSystemSettingEnabled';Value=0})}
    @{Id='SettingsAds';Name='Suggestions inside the Settings app';Scope='User';Suggest='Recommended';When='Next time you open Settings';Why='Stops suggested content and promotions shown in Settings.';Values=@(
        @{Path='Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';Name='SubscribedContent-353694Enabled';Value=0}
        @{Path='Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';Name='SubscribedContent-353696Enabled';Value=0})}
    @{Id='LockScreenAds';Name='Tips and ads on the lock screen';Scope='User';Suggest='Recommended';When='Next time the screen locks';Why='Stops "fun facts, tips and more" and promotions on the lock screen. Your lock-screen picture stays.';Values=@(
        @{Path='Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';Name='RotatingLockScreenOverlayEnabled';Value=0}
        @{Path='Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';Name='SubscribedContent-338387Enabled';Value=0})}
    @{Id='ExplorerAds';Name='Promotions in File Explorer';Scope='User';Suggest='Recommended';When='Next time File Explorer opens';Why='Stops OneDrive / Microsoft 365 promotions shown in File Explorer.';Values=@(
        @{Path='Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced';Name='ShowSyncProviderNotifications';Value=0})}
    @{Id='AdvertisingId';Name='Advertising ID and tailored experiences';Scope='User';Suggest='Recommended';When='From now on';Why='Apps can no longer use an advertising ID to show you personalised ads, and Microsoft does not use diagnostic data to tailor tips and ads for you.';Values=@(
        @{Path='Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo';Name='Enabled';Value=0}
        @{Path='Software\Microsoft\Windows\CurrentVersion\Privacy';Name='TailoredExperiencesWithDiagnosticDataEnabled';Value=0})}
    @{Id='BingInSearch';Name='Bing web results in Start search';Scope='User';Suggest='Your call';When='After you sign out and back in';Why='Start search shows only your apps, files and settings instead of Bing web results. Searching the web still works in your browser.';Values=@(
        @{Path='Software\Microsoft\Windows\CurrentVersion\Search';Name='BingSearchEnabled';Value=0}
        @{Path='Software\Policies\Microsoft\Windows\Explorer';Name='DisableSearchBoxSuggestions';Value=1})}
    @{Id='Copilot';Name='Copilot button and built-in Copilot';Scope='User';Suggest='Your call';When='After you sign out and back in';Why='Hides the Copilot taskbar button and turns off the built-in Windows Copilot. The separate Copilot app (if installed) is in the apps list above.';Values=@(
        @{Path='Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced';Name='ShowCopilotButton';Value=0}
        @{Path='Software\Policies\Microsoft\Windows\WindowsCopilot';Name='TurnOffWindowsCopilot';Value=1})}
    @{Id='Recall';Name='Recall snapshots';Scope='User';Suggest='Recommended';When='After you sign out and back in';Why='Stops Recall from saving snapshots of your screen (only on Copilot+ PCs; harmless elsewhere).';Values=@(
        @{Path='Software\Policies\Microsoft\Windows\WindowsAI';Name='DisableAIDataAnalysis';Value=1})}
    @{Id='Widgets';Name='Widgets and the news feed';Scope='Machine';Suggest='Your call';When='After you sign out and back in';Why='Turns off the Widgets board and its news feed for this PC (a Windows policy, needs administrator). Its background process stops using RAM.';Values=@(
        @{Path='SOFTWARE\Policies\Microsoft\Dsh';Name='AllowNewsAndInterests';Value=0})}
    @{Id='Telemetry';Name='Send only required diagnostic data';Scope='Machine';Suggest='Your call';When='From now on';Why='Limits diagnostic data sent to Microsoft to the "required" level (a Windows policy, needs administrator). Settings may then say "some settings are managed by your organization" - that is this policy.';Values=@(
        @{Path='SOFTWARE\Policies\Microsoft\Windows\DataCollection';Name='AllowTelemetry';Value=1})}
    # 5.18.0 research (WinUtil essential tweaks, O&O ShutUp10++ "recommended", Microsoft's documented policies).
    # YUMRAM writes and undoes every value itself (exact originals saved first) - no Windows tool does it.
    @{Id='AccountNags';Name='Microsoft account nags in Start';Scope='User';Suggest='Recommended';When='Next time you open Start';Why='Stops the "back up your PC" / "finish setting up your account" notices on your picture in Start.';Values=@(
        @{Path='Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced';Name='Start_AccountNotifications';Value=0})}
    @{Id='FeedbackPrompts';Name='Windows asking for feedback';Scope='User';Suggest='Recommended';When='From now on';Why='Stops the "How likely are you to recommend Windows?" pop-ups.';Values=@(
        @{Path='Software\Microsoft\Siuf\Rules';Name='NumberOfSIUFInPeriod';Value=0}
        @{Path='Software\Microsoft\Siuf\Rules';Name='PeriodInNanoSeconds';Value=0})}
    @{Id='SuggestedActions';Name='Suggested actions when you copy text';Scope='User';Suggest='Recommended';When='From now on';Why='Stops the pop-up that offers to call or add a calendar event when you copy a phone number or date.';Values=@(
        @{Path='Software\Microsoft\Windows\CurrentVersion\SmartActionPlatform\SmartClipboard';Name='Disabled';Value=1})}
    @{Id='GameDvr';Name='Background game recording (Game DVR)';Scope='User';Suggest='Your call';When='Next game you start';Why='Stops Xbox Game Bar from recording the last minutes of every game in the background (it costs CPU / GPU and can cause stutter). Game Bar itself still opens with Win+G.';Values=@(
        @{Path='System\GameConfigStore';Name='GameDVR_Enabled';Value=0}
        @{Path='Software\Microsoft\Windows\CurrentVersion\GameDVR';Name='AppCaptureEnabled';Value=0})}
    @{Id='StartRecent';Name='Recent files in Start and jump lists';Scope='User';Suggest='Your call';When='Next time you open Start';Why='Start and the taskbar stop listing the files you opened recently (privacy on a shared PC).';Values=@(
        @{Path='Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced';Name='Start_TrackDocs';Value=0})}
    @{Id='ExplorerRecent';Name='Recent and Office.com files in File Explorer Home';Scope='User';Suggest='Your call';When='Next time File Explorer opens';Why='File Explorer''s Home stops showing your recent files, frequent folders and files from Office.com / OneDrive.';Values=@(
        @{Path='Software\Microsoft\Windows\CurrentVersion\Explorer';Name='ShowRecent';Value=0}
        @{Path='Software\Microsoft\Windows\CurrentVersion\Explorer';Name='ShowFrequent';Value=0}
        @{Path='Software\Microsoft\Windows\CurrentVersion\Explorer';Name='ShowCloudFilesInQuickAccess';Value=0})}
    @{Id='SpotlightIcon';Name='"Learn about this picture" desktop icon';Scope='User';Suggest='Recommended';When='After the desktop refreshes (sign out and back in)';Why='Hides the Spotlight icon Windows puts on the desktop with a Bing link.';Values=@(
        @{Path='Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel';Name='{2cc5ca98-6485-489a-920e-b3e88a6ccce3}';Value=1})}
    @{Id='TaskViewButton';Name='Task View button on the taskbar';Scope='User';Suggest='Your call';When='Right away (or after Explorer restarts)';Why='Removes the Task View button. Win+Tab still opens it.';Values=@(
        @{Path='Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced';Name='ShowTaskViewButton';Value=0})}
    @{Id='SearchBox';Name='Big search box on the taskbar';Scope='User';Suggest='Your call';When='Right away (or after Explorer restarts)';Why='Shows a small search icon instead of the wide box (more room for your apps; the box shows Bing "highlights").';Values=@(
        @{Path='Software\Microsoft\Windows\CurrentVersion\Search';Name='SearchboxTaskbarMode';Value=1})}
    @{Id='ActivityHistory';Name='Activity history';Scope='Machine';Suggest='Recommended';When='From now on';Why='Windows stops keeping (and uploading) a timeline of the apps, files and sites you used (a Windows policy, needs administrator).';Values=@(
        @{Path='SOFTWARE\Policies\Microsoft\Windows\System';Name='PublishUserActivities';Value=0}
        @{Path='SOFTWARE\Policies\Microsoft\Windows\System';Name='UploadUserActivities';Value=0})}
    @{Id='EdgeExtras';Name='Edge running in the background, sidebar and shopping';Scope='Machine';Suggest='Your call';When='Next time Edge starts';Why='Edge stops pre-loading at sign-in (startup boost) and running after you close it, and hides the Copilot sidebar, shopping pop-ups and "recommendations". Edge itself is not touched. Edge will then say "managed by your organization" - that is these policies (needs administrator).';Values=@(
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='StartupBoostEnabled';Value=0}
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='BackgroundModeEnabled';Value=0}
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='HubsSidebarEnabled';Value=0}
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='EdgeShoppingAssistantEnabled';Value=0}
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='ShowRecommendationsEnabled';Value=0})}
    @{Id='ChromeBackground';Name='Chrome running after you close it';Scope='Machine';Suggest='Your call';When='Next time Chrome starts';Why='Chrome stops staying in memory after its last window closes. Chrome will then say "managed by your organization" - that is this policy (needs administrator).';Values=@(
        @{Path='SOFTWARE\Policies\Google\Chrome';Name='BackgroundModeEnabled';Value=0})}
    # 5.27.8 (research: Raphire/Win11Debloat 2026, Microsoft's WindowsAI / Edge / Chrome / Brave policy lists): AI features
    # and ads Windows and the browsers added in 2025-2026. Needs = shown only when that program is installed.
    @{Id='ClickToDo';Name='Click to Do (AI actions on screen content)';Scope='User';Suggest='Your call';When='After you sign out and back in';Why='Turns off Click to Do, the Copilot+ PC tool that reads what is on your screen to suggest AI actions (Win+click). Harmless on other PCs.';Values=@(
        @{Path='Software\Policies\Microsoft\Windows\WindowsAI';Name='DisableClickToDo';Value=1})}
    @{Id='NotepadAI';Name='AI in Notepad (Copilot rewrite and summarize)';Scope='Machine';Suggest='Your call';When='Next time Notepad starts';Why='Removes Copilot, Rewrite and Summarize from Notepad - plain Notepad stays. A Notepad policy (needs administrator).';Values=@(
        @{Path='SOFTWARE\Policies\WindowsNotepad';Name='DisableAIFeatures';Value=1})}
    @{Id='PaintAI';Name='AI in Paint (Cocreator, Image Creator, generative fill and erase)';Scope='Machine';Suggest='Your call';When='Next time Paint starts';Why='Turns off Paint''s AI tools (they need a Microsoft account and send your picture and prompt online). Drawing, layers and the rest of Paint stay. Paint policies (needs administrator).';Values=@(
        @{Path='SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint';Name='DisableCocreator';Value=1}
        @{Path='SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint';Name='DisableImageCreator';Value=1}
        @{Path='SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint';Name='DisableGenerativeFill';Value=1}
        @{Path='SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint';Name='DisableGenerativeErase';Value=1}
        @{Path='SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint';Name='DisableRemoveBackground';Value=1})}
    @{Id='Settings365Ads';Name='Microsoft 365 and account ads on Settings Home';Scope='Machine';Suggest='Recommended';When='Next time you open Settings';Why='Stops the Microsoft 365, OneDrive storage and Game Pass promotions on the Settings home page (a Windows policy, needs administrator).';Values=@(
        @{Path='SOFTWARE\Policies\Microsoft\Windows\CloudContent';Name='DisableConsumerAccountStateContent';Value=1})}
    @{Id='PhoneLinkStart';Name='Phone Link panel in Start';Scope='User';Suggest='Your call';When='Next time you open Start';Why='Removes the "your phone" side panel from the Start menu. Phone Link itself still works.';Values=@(
        @{Path='Software\Microsoft\Windows\CurrentVersion\Start\Companions\Microsoft.YourPhone_8wekyb3d8bbwe';Name='IsEnabled';Value=0})}
    @{Id='DeliveryOptimization';Name='Uploading Windows updates to other PCs';Scope='Machine';Suggest='Your call';When='From now on';Why='Windows can share downloaded updates with other PCs, which uses your upload bandwidth (noticeable in online games). With this, updates come only from Microsoft. A Windows policy (needs administrator).';Values=@(
        @{Path='SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization';Name='DODownloadMode';Value=0})}
    @{Id='EdgeAI';Name='Copilot and AI features in Edge';Scope='Machine';Suggest='Your call';When='Next time Edge starts';Why='Copilot can no longer read the page you are on, and the Copilot icon, AI history search, "help me write" and the on-device AI model download are turned off. Edge policies (needs administrator).';Values=@(
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='CopilotPageContext';Value=0}
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='CopilotCDPPageContext';Value=0}
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='Microsoft365CopilotChatIconEnabled';Value=0}
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='EdgeHistoryAISearchEnabled';Value=0}
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='ComposeInlineEnabled';Value=0}
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='NewTabPageBingChatEnabled';Value=0}
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='GenAILocalFoundationalModelSettings';Value=1})}
    @{Id='EdgeAds';Name='Ads, news feed and nags in Edge';Scope='Machine';Suggest='Recommended';When='Next time Edge starts';Why='Removes the MSN news feed on new tabs, Microsoft Rewards, first-run and "make Edge your default" prompts, feedback pop-ups and promoted extras. Edge policies (needs administrator).';Values=@(
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='NewTabPageContentEnabled';Value=0}
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='ShowMicrosoftRewards';Value=0}
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='HideFirstRunExperience';Value=1}
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='UserFeedbackAllowed';Value=0}
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='DefaultBrowserSettingsCampaignEnabled';Value=0}
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='SpotlightExperiencesAndRecommendationsEnabled';Value=0}
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='ShowAcrobatSubscriptionButton';Value=0}
        @{Path='SOFTWARE\Policies\Microsoft\Edge';Name='WalletDonationEnabled';Value=0})}
    @{Id='ChromeAI';Name='Gemini and AI features in Chrome';Scope='Machine';Suggest='Your call';When='Next time Chrome starts';Why='Turns off Gemini in Chrome, AI Mode, "help me write", tab compare, AI history search and AI themes, and stops Chrome downloading its on-device AI model (several GB on disk). Chrome policies (needs administrator).';Needs=@('%ProgramFiles%\Google\Chrome\Application\chrome.exe','%ProgramFiles(x86)%\Google\Chrome\Application\chrome.exe','%LOCALAPPDATA%\Google\Chrome\Application\chrome.exe');Values=@(
        @{Path='SOFTWARE\Policies\Google\Chrome';Name='GeminiSettings';Value=1}
        @{Path='SOFTWARE\Policies\Google\Chrome';Name='AIModeSettings';Value=1}
        @{Path='SOFTWARE\Policies\Google\Chrome';Name='HelpMeWriteSettings';Value=2}
        @{Path='SOFTWARE\Policies\Google\Chrome';Name='TabCompareSettings';Value=2}
        @{Path='SOFTWARE\Policies\Google\Chrome';Name='HistorySearchSettings';Value=2}
        @{Path='SOFTWARE\Policies\Google\Chrome';Name='CreateThemesSettings';Value=2}
        @{Path='SOFTWARE\Policies\Google\Chrome';Name='GenAILocalFoundationalModelSettings';Value=1})}
    @{Id='BraveExtras';Name='Brave Rewards, Wallet, VPN, Leo AI and News';Scope='Machine';Suggest='Your call';When='Next time Brave starts';Why='Hides Brave''s crypto rewards, crypto wallet, paid VPN, Leo AI chat, Talk and News - browsing and the ad blocker stay. Brave policies (needs administrator).';Needs=@('%ProgramFiles%\BraveSoftware\Brave-Browser\Application\brave.exe','%ProgramFiles(x86)%\BraveSoftware\Brave-Browser\Application\brave.exe','%LOCALAPPDATA%\BraveSoftware\Brave-Browser\Application\brave.exe');Values=@(
        @{Path='SOFTWARE\Policies\BraveSoftware\Brave';Name='BraveRewardsDisabled';Value=1}
        @{Path='SOFTWARE\Policies\BraveSoftware\Brave';Name='BraveWalletDisabled';Value=1}
        @{Path='SOFTWARE\Policies\BraveSoftware\Brave';Name='BraveVPNDisabled';Value=1}
        @{Path='SOFTWARE\Policies\BraveSoftware\Brave';Name='BraveAIChatEnabled';Value=0}
        @{Path='SOFTWARE\Policies\BraveSoftware\Brave';Name='BraveTalkDisabled';Value=1}
        @{Path='SOFTWARE\Policies\BraveSoftware\Brave';Name='BraveNewsDisabled';Value=1})}
)

function Test-YumBloatTweakNeeded {
    # A tweak with Needs (program files like %ProgramFiles%\...\chrome.exe, or registry keys under HKLM / HKCU) is shown only when one exists.
    param($Tweak)
    $needs=$null
    if($Tweak -is [hashtable]){ $needs=$Tweak['Needs'] } elseif($Tweak.PSObject.Properties['Needs']){ $needs=$Tweak.Needs }   # strict mode: other rows have no Needs
    if(-not $needs){ return $true }
    foreach($n in @($needs)){
        if($n -like '%*'){ if([IO.File]::Exists([Environment]::ExpandEnvironmentVariables($n))){ return $true }; continue }   # a program file
        foreach($h in 'HKLM:\','HKCU:\'){ if(Test-Path -LiteralPath ($h+$n)){ return $true } }   # a registry key
    }
    return $false
}

function Get-YumBloatUndoPath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'windows-bloat-undo.json') }
function Get-YumBloatHistoryPath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'windows-bloat-history.json') }

function Read-YumBloatJson {
    param([string]$Path)
    try{ if(Test-Path -LiteralPath $Path){ $o=Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json; return $o } }catch{}   # PS 5.1: assign first
    return $null
}

function Test-YumBloatNeverRemove {
    param([string]$Name)
    foreach($n in $script:YumBloatNever){ if($Name -like $n){return $true} }
    return $false
}

function Find-YumBloatCatalogEntry {
    param([string]$Name,[object[]]$Catalog=$script:YumBloatApps)
    if([string]::IsNullOrWhiteSpace($Name) -or (Test-YumBloatNeverRemove $Name)){return $null}
    foreach($e in $Catalog){ if($Name -like [string]$e.Id){return $e} }
    return $null
}

function Get-YumBloatAppData {
    # What an app has saved in its own folder (5.29.3, Q-058): Windows deletes it when the app is removed. Unread = it could
    # not be looked at, or only in part.
    param([string]$PackageFamilyName,[string]$Root=(Join-Path $env:LOCALAPPDATA 'Packages'))
    $n=0; $b=[long]0; $unread=$false
    if($PackageFamilyName -notmatch '^[\w\.\-]+$'){ return [pscustomobject]@{Files=0;Bytes=[long]0;Unread=$true} }
    foreach($sub in 'LocalState','RoamingState','LocalCache','SystemAppData\wgs'){   # wgs: saved games of Xbox-type games
        $d=Join-Path (Join-Path $Root $PackageFamilyName) $sub
        if(-not [IO.Directory]::Exists($d)){ continue }
        try{ foreach($f in (New-Object IO.DirectoryInfo($d)).EnumerateFiles('*',[IO.SearchOption]::AllDirectories)){ $n++; $b+=$f.Length; if($n -ge 20000){ $unread=$true; break } } }catch{ $unread=$true }
    }
    return [pscustomobject]@{Files=$n;Bytes=$b;Unread=$unread}
}

function Get-YumBloatOwnText {
    # What is lost with these apps, in one text for the question: '' = none of them keeps anything of yours.
    param($Apps)
    $lines=@(@($Apps) | Where-Object { $null -ne $_ -and $_.PSObject.Properties['Own'] -and [string]$_.Own } | ForEach-Object { '  •  {0}: {1}' -f $_.Name,$_.Own })
    if(-not $lines.Count){ return '' }
    return ('NOT coming back: what was saved inside the app. Windows deletes that together with the app. It can be:'+[Environment]::NewLine+($lines -join [Environment]::NewLine)+[Environment]::NewLine+'Save or export it first if you want to keep it.')
}

function ConvertTo-YumBloatAppRows {
    # Packages (Get-AppxPackage objects, or test objects with the same properties) -> rows for known bloat only.
    # Only an app in which nothing saved was found is 'Remove' (5.29.3, Q-058): a used one, or one that couldn't be looked at, never is. -DataReader: for tests.
    param([object[]]$Packages,[object[]]$Provisioned=@(),[object[]]$Catalog=$script:YumBloatApps,[scriptblock]$DataReader={ param($pfn) Get-YumBloatAppData -PackageFamilyName $pfn })
    $rows=New-Object System.Collections.Generic.List[object]
    $seen=@{}
    foreach($p in @($Packages)){
        try{
            $name=[string]$p.Name
            if($seen.ContainsKey($name)){continue}
            if([bool]$p.IsFramework -or [bool]$p.NonRemovable){continue}
            $e=Find-YumBloatCatalogEntry -Name $name -Catalog $Catalog; if($null -eq $e){continue}
            $prov=@($Provisioned | Where-Object { [string]$_.DisplayName -eq $name })
            $seen[$name]=$true
            $own=$(if($e.ContainsKey('Own')){[string]$e.Own}else{''}); $suggest=[string]$e.Suggest; $why=[string]$e.Why
            $data=[pscustomobject]@{Files=0;Bytes=[long]0;Unread=$true}; try{ $data=& $DataReader ([string]$p.PackageFamilyName) }catch{}
            if($suggest -eq 'Remove' -and ($data.Files -gt 0 -or $data.Unread)){ $suggest='Your call'; $why+=$(if($data.Files -gt 0){' It has saved something on this PC, so look inside it before you remove it.'}else{' YUMRAM couldn''t check whether it has saved something, so look inside it before you remove it.'}) }
            [void]$rows.Add([pscustomobject]@{Kind='App';Key=('app|'+$name);Name=[string]$e.Name;PackageName=$name;PackageFullName=[string]$p.PackageFullName;PackageFamilyName=[string]$p.PackageFamilyName;Version=[string]$p.Version;Publisher=$(if([string]$p.Publisher -match 'CN=([^,]+)'){$Matches[1]}else{[string]$p.Publisher});Suggest=$suggest;Why=$why;Own=$own;DataFiles=[int]$data.Files;DataBytes=[long]$data.Bytes;Provisioned=($prov.Count -gt 0);ProvisionedName=$(if($prov.Count){[string]$prov[0].PackageName}else{''});State='Installed'})
        }catch{}
    }
    return @($rows | Sort-Object @{Expression={if($_.Suggest -eq 'Remove'){0}else{1}}},Name)
}

function Select-YumBloatBulkApps {
    # 5.29.3 (Q-058): the list was read when the page was loaded, and an app may have saved something since. So at the click
    # every app about to be offered together is looked at again: one that has saved something by now, or that can't be
    # looked at, leaves the offer and its row says why. -DataReader: for tests.
    param([object[]]$Apps,[scriptblock]$DataReader={ param($pfn) Get-YumBloatAppData -PackageFamilyName $pfn })
    $go=New-Object System.Collections.Generic.List[object]; $left=New-Object System.Collections.Generic.List[object]
    foreach($a in @($Apps | Where-Object { $null -ne $_ -and $_.Suggest -eq 'Remove' })){
        $d=[pscustomobject]@{Files=0;Bytes=[long]0;Unread=$true}; try{ $d=& $DataReader ([string]$a.PackageFamilyName) }catch{ $d=[pscustomobject]@{Files=0;Bytes=[long]0;Unread=$true} }
        if($null -eq $d -or $d.Files -gt 0 -or $d.Unread){
            $why=$(if($null -ne $d -and $d.Files -gt 0){'It has saved something on this PC, so look inside it before you remove it.'}else{'YUMRAM couldn''t check whether it has saved something, so look inside it before you remove it.'})
            $a.Suggest='Your call'; if(([string]$a.Why).IndexOf($why) -lt 0){ $a.Why=(([string]$a.Why)+' '+$why).Trim() }
            [void]$left.Add([pscustomobject]@{App=$a;Why=$why})
        } else { [void]$go.Add($a) }
    }
    return [pscustomobject]@{Apps=$go.ToArray();Left=$left.ToArray()}
}
function Get-YumBloatLeftText {
    # One line per app that left the offer at the click: its name and why.
    param([object[]]$Left)
    return ((@($Left | Where-Object { $null -ne $_ }) | ForEach-Object { '{0}: {1}' -f $_.App.Name,$_.Why }) -join [Environment]::NewLine)
}

function Get-YumWindowsBloatList {
    # Real scan: @{Read;Apps}. Provisioned packages are only readable as administrator.
    # 5.29.3 (Q-064): Read=$false when Windows gave no app list (an error, or not one app: Windows itself always has some), so
    # nobody takes an empty list for "nothing left".
    $pk=@();try{ $pk=@(Get-AppxPackage -ErrorAction Stop | Where-Object { $null -ne $_ }) }catch{ try{Write-YumLog ('Windows bloat: app list unavailable: {0}' -f $_.Exception.Message)}catch{} }
    $prov=@();try{ if(Test-YumIsElevated){ $prov=@(Get-AppxProvisionedPackage -Online -ErrorAction Stop) } }catch{}
    return [pscustomobject]@{Read=($pk.Count -gt 0);Apps=@(ConvertTo-YumBloatAppRows -Packages $pk -Provisioned $prov)}
}

function Get-YumWindowsBloatApps { return @((Get-YumWindowsBloatList).Apps) }

function Add-YumBloatHistory {
    param([object]$Entry)
    try{
        $h=New-Object System.Collections.Generic.List[object]
        $old=Read-YumBloatJson (Get-YumBloatHistoryPath); foreach($x in @($old)){ if($null -ne $x){[void]$h.Add($x)} }
        [void]$h.Add($Entry)
        ConvertTo-Json -InputObject @($h.ToArray()) -Depth 4 | Set-Content -LiteralPath (Get-YumBloatHistoryPath) -Encoding UTF8
    }catch{ try{Write-YumLogException -Context 'Windows bloat history save failed' -Exception $_.Exception}catch{} }
}

function Get-YumBloatHistory { $h=Read-YumBloatJson (Get-YumBloatHistoryPath); return @($h | Where-Object { $null -ne $_ }) }

function Remove-YumWindowsBloatApp {
    # Removes one catalog app for the current user; with -ForNewUsers (administrator) also de-provisions it.
    # -Remover / -Deprovisioner exist for tests (they replace the real Appx calls).
    param([Parameter(Mandatory)]$App,[switch]$ForNewUsers,[scriptblock]$Remover,[scriptblock]$Deprovisioner)
    try{
        if($null -eq (Find-YumBloatCatalogEntry -Name ([string]$App.PackageName))){ return [pscustomobject]@{Success=$false;Reason='Not on YUMRAM''s list of removable Windows apps.'} }
        if($null -eq $Remover){ $Remover={ param($full) Remove-AppxPackage -Package $full -ErrorAction Stop } }
        if($null -eq $Deprovisioner){ $Deprovisioner={ param($prov) Remove-AppxProvisionedPackage -Online -PackageName $prov -ErrorAction Stop | Out-Null } }
        & $Remover ([string]$App.PackageFullName)
        $dep=$false;$depNote=''
        if($ForNewUsers -and [string]$App.ProvisionedName){
            if(Test-YumIsElevated){ try{ & $Deprovisioner ([string]$App.ProvisionedName); $dep=$true }catch{ $depNote=(' It is still installed for new user accounts: {0}' -f $_.Exception.Message) } }
            else{ $depNote=' New user accounts will still get it (that part needs administrator).' }
        }
        Add-YumBloatHistory -Entry ([pscustomobject]@{Time=(Get-Date).ToString('s');Name=[string]$App.Name;PackageName=[string]$App.PackageName;PackageFamilyName=[string]$App.PackageFamilyName;Version=[string]$App.Version;ForNewUsers=$dep})
        try{Write-YumLog ('Windows bloat: removed {0} ({1}){2}.' -f $App.Name,$App.PackageName,$(if($dep){', also for new users'}else{''}))}catch{}
        return [pscustomobject]@{Success=$true;Reason=('{0} removed{1}. You can install it again from the Microsoft Store.{2}' -f $App.Name,$(if($dep){' (also for new user accounts)'}else{''}),$depNote)}
    }catch{
        try{Write-YumLogException -Context ('Windows bloat: removing {0} failed' -f $App.PackageName) -Exception $_.Exception}catch{}
        return [pscustomobject]@{Success=$false;Reason=('{0} could not be removed: {1}' -f $App.Name,$_.Exception.Message)}
    }
}

function Open-YumBloatStorePage {
    param([string]$PackageFamilyName)
    if([string]::IsNullOrWhiteSpace($PackageFamilyName)){return}
    Start-Process ('ms-windows-store://pdp/?PFN={0}' -f $PackageFamilyName)
}

# ---------------------------------------------------------------- settings
function Get-YumBloatRegistryKey {
    param([string]$Scope,[string]$Path,[switch]$Write)
    $hive=if($Scope -eq 'Machine'){[Microsoft.Win32.Registry]::LocalMachine}else{[Microsoft.Win32.Registry]::CurrentUser}
    if($Write){ return $hive.CreateSubKey($Path) }
    return $hive.OpenSubKey($Path)
}

function Get-YumBloatTweakState {
    # 'Done' = every value is at YUMRAM's setting; 'Windows default' = none is; 'Partly' otherwise.
    param([Parameter(Mandatory)]$Tweak)
    $hit=0;$n=0
    foreach($v in @($Tweak.Values)){
        $n++
        try{ $k=Get-YumBloatRegistryKey -Scope $Tweak.Scope -Path $v.Path; if($null -ne $k){ try{ $cur=$k.GetValue($v.Name,$null); if($null -ne $cur -and [int]$cur -eq [int]$v.Value){$hit++} }finally{$k.Close()} } }catch{}
    }
    if($n -gt 0 -and $hit -eq $n){return 'Done'}
    if($hit -eq 0){return 'Windows default'}
    return 'Partly'
}

function Set-YumBloatTweak {
    # Apply: save each original value (or "did not exist") once, then write YUMRAM's value.
    # Undo: put every saved original back exactly (delete values that did not exist before).
    param([Parameter(Mandatory)]$Tweak,[switch]$Undo)
    if($Tweak.Scope -eq 'Machine' -and -not (Test-YumIsElevated)){ return [pscustomobject]@{Success=$false;Reason=('"{0}" is a Windows policy for the whole PC; run YUMRAM as administrator to change it.' -f $Tweak.Name)} }
    try{
        $undoAll=@{}
        $saved=Read-YumBloatJson (Get-YumBloatUndoPath)
        if($null -ne $saved){ foreach($p in $saved.PSObject.Properties){ $undoAll[$p.Name]=@($p.Value) } }
        if(-not $Undo){
            if(-not $undoAll.ContainsKey($Tweak.Id)){
                $orig=New-Object System.Collections.Generic.List[object]
                foreach($v in @($Tweak.Values)){
                    $existed=$false;$val=$null;$kind=''
                    $k=Get-YumBloatRegistryKey -Scope $Tweak.Scope -Path $v.Path
                    if($null -ne $k){ try{ $val=$k.GetValue($v.Name,$null,'DoNotExpandEnvironmentNames'); if($null -ne $val){$existed=$true;$kind=[string]$k.GetValueKind($v.Name)} }finally{$k.Close()} }
                    [void]$orig.Add([pscustomobject]@{Path=$v.Path;Name=$v.Name;Existed=$existed;Kind=$kind;Value=$val})
                }
                $undoAll[$Tweak.Id]=@($orig.ToArray())
                ConvertTo-Json -InputObject $undoAll -Depth 5 | Set-Content -LiteralPath (Get-YumBloatUndoPath) -Encoding UTF8
            }
            foreach($v in @($Tweak.Values)){ $k=Get-YumBloatRegistryKey -Scope $Tweak.Scope -Path $v.Path -Write; try{ $k.SetValue($v.Name,[int]$v.Value,[Microsoft.Win32.RegistryValueKind]::DWord) }finally{$k.Close()} }
            try{Write-YumLog ('Windows bloat: turned off "{0}" (originals saved for undo).' -f $Tweak.Name)}catch{}
            return [pscustomobject]@{Success=$true;Reason=('Done: {0}. Takes effect: {1}.' -f $Tweak.Name,$Tweak.When)}
        } else {
            if(-not $undoAll.ContainsKey($Tweak.Id)){ return [pscustomobject]@{Success=$false;Reason=('Nothing to undo for "{0}": YUMRAM did not change it.' -f $Tweak.Name)} }
            foreach($o in @($undoAll[$Tweak.Id])){
                $k=Get-YumBloatRegistryKey -Scope $Tweak.Scope -Path ([string]$o.Path) -Write
                try{
                    if([bool]$o.Existed){
                        $kind=[Microsoft.Win32.RegistryValueKind]::DWord;try{if([string]$o.Kind){$kind=[Microsoft.Win32.RegistryValueKind][string]$o.Kind}}catch{}
                        # JSON brings back numbers/arrays; give SetValue the exact .NET type for the kind (review fix:
                        # binary and multi-string originals used to throw and leave the undo half-done).
                        $val=$o.Value
                        switch($kind){
                            ([Microsoft.Win32.RegistryValueKind]::DWord){ $val=[int]$val }
                            ([Microsoft.Win32.RegistryValueKind]::QWord){ $val=[int64]$val }
                            ([Microsoft.Win32.RegistryValueKind]::Binary){ $val=[byte[]]@($val | ForEach-Object { [byte]$_ }) }
                            ([Microsoft.Win32.RegistryValueKind]::MultiString){ $val=[string[]]@($val | ForEach-Object { [string]$_ }) }
                            default{ $val=[string]$val }
                        }
                        $k.SetValue([string]$o.Name,$val,$kind)
                    } else { $k.DeleteValue([string]$o.Name,$false) }
                }finally{$k.Close()}
            }
            $undoAll.Remove($Tweak.Id)
            ConvertTo-Json -InputObject $undoAll -Depth 5 | Set-Content -LiteralPath (Get-YumBloatUndoPath) -Encoding UTF8
            try{Write-YumLog ('Windows bloat: undid "{0}" (original values restored).' -f $Tweak.Name)}catch{}
            # Q-152: a service that was turned off here may have stopped already, so nothing about it still running.
            return [pscustomobject]@{Success=$true;Reason=('Undone: {0} is back to how it was. Takes effect: {1}.' -f $Tweak.Name,([string]$Tweak.When).Replace(' (it keeps running until then)',''))}
        }
    }catch{
        try{Write-YumLogException -Context ('Windows bloat setting "{0}" failed' -f $Tweak.Name) -Exception $_.Exception}catch{}
        return [pscustomobject]@{Success=$false;Reason=('"{0}" could not be changed: {1}' -f $Tweak.Name,$_.Exception.Message)}
    }
}

function Test-YumBloatTweakUndoable {
    param([Parameter(Mandatory)]$Tweak)
    $saved=Read-YumBloatJson (Get-YumBloatUndoPath)
    return ($null -ne $saved -and $null -ne $saved.PSObject.Properties[[string]$Tweak.Id])
}

function Get-YumWindowsBloatTweakRows {
    param([object[]]$Tweaks=$script:YumBloatTweaks)
    foreach($t in $Tweaks){
        if(-not (Test-YumBloatTweakNeeded $t) -and -not (Test-YumBloatTweakUndoable -Tweak $t)){ continue }   # 5.27.8: browser not installed (kept while it can be undone)
        $state=Get-YumBloatTweakState -Tweak $t
        [pscustomobject]@{Kind='Setting';Key=('set|'+$t.Id);Tweak=$t;Name=[string]$t.Name;Suggest=[string]$t.Suggest;Why=[string]$t.Why;When=[string]$t.When;Scope=[string]$t.Scope;State=$(if($state -eq 'Done'){'Off'}elseif($state -eq 'Partly'){'Partly off'}else{'On'});Undoable=(Test-YumBloatTweakUndoable -Tweak $t)}
    }
}

# 5.24.0 (user: "determine not bloat but unneeded or unwanted functions and processes that are doing nothing").
# (1) Services that start with Windows for hardware or features this PC does not have (no printer, no Bluetooth radio,
# no smart-card reader, location off...). Each one becomes a Windows bloat "setting": start it only when needed
# (Manual = Windows still starts it the moment something asks for it), with the original value saved for exact Undo.
# (2) Background programs with no window that sit idle (almost no CPU since they started) but hold memory.
function Get-YumPresentDeviceClasses {
    # 5.29.3 (D-041): $null when Windows gave no list. An empty one read as "no Bluetooth, no card reader" on every PC.
    $c=@{}; try{ foreach($d in @(Get-CimInstance Win32_PnPEntity -ErrorAction Stop)){ $k=[string]$d.PNPClass; if($k){ $c[$k]=1+[int]$c[$k] } } }catch{ return $null }
    if(-not $c.Count){ return $null }
    return $c
}
function Test-YumServiceStartsItself {
    # 5.29.3 (Q-148, D-047 addendum 7): does Windows itself start this service when something needs it? Only then may the page offer
    # "Start only when needed". Windows keeps that as a start trigger with the service (TriggerInfo, Action 1 = start), and not every
    # Windows has one for each service: without it, the print service stayed off and printing failed.
    param([string]$Service)
    $yes=$false
    try{
        $k=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Services\'+$Service+'\TriggerInfo')
        if($null -ne $k){ try{ foreach($n in $k.GetSubKeyNames()){ $t=$k.OpenSubKey($n); if($null -ne $t){ try{ if([int]$t.GetValue('Action',0) -eq 1){ $yes=$true } }finally{ $t.Close() } } } }finally{ $k.Close() } }
    }catch{ $yes=$false }
    return $yes
}
function Get-YumIdleServiceTweaks {
    param([hashtable]$Classes=$null)
    if($null -eq $Classes){ $Classes=Get-YumPresentDeviceClasses }
    $known=($null -ne $Classes); if(-not $known){ $Classes=@{} }   # no list: nothing is called missing
    $printersRead=$false; $realPrinters=@(); try{ $realPrinters=@(Get-CimInstance Win32_Printer -ErrorAction Stop | Where-Object { [string]$_.Name -notmatch '(?i)Print to PDF|XPS Document Writer|OneNote|^Fax$|Send To|Snagit|Adobe PDF|PDF' }); $printersRead=$true }catch{}
    $locationOff=$false; try{ $locationOff=([string](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\location' -ErrorAction Stop).Value -eq 'Deny') }catch{}
    $catalog=@(
        @{Svc='Spooler';Name='Print Spooler - no printer connected';Need=($printersRead -and $realPrinters.Count -eq 0);Suggest='Your call';Why='The print service runs all the time, but no real printer is set up on this PC. If you print or save as PDF, or want to add a printer, keep it as it is.'}
        @{Svc='Fax';Name='Fax service - no fax modem';Need=($known -and -not $Classes.ContainsKey('Modem'));Suggest='Your call';Why='Sends and receives faxes through a fax modem; this PC has none.'}
        @{Svc='bthserv';Name='Bluetooth service - no Bluetooth on this PC';Need=($known -and -not $Classes.ContainsKey('Bluetooth'));Suggest='Your call';Why='Looks after Bluetooth devices; this PC has no Bluetooth radio.'}
        @{Svc='SCardSvr';Name='Smart card service - no card reader';Need=($known -and -not $Classes.ContainsKey('SmartCardReader'));Suggest='Your call';Why='Reads smart cards (work or ID cards) through a card reader; none is connected.'}
        @{Svc='ScDeviceEnum';Name='Smart card device enumeration - no card reader';Need=($known -and -not $Classes.ContainsKey('SmartCardReader'));Suggest='Your call';Why='Finds smart-card readers; none is connected.'}
        @{Svc='WbioSrvc';Name='Biometric service - no fingerprint reader or face camera';Need=($known -and -not $Classes.ContainsKey('Biometric'));Suggest='Your call';Why='Runs fingerprint readers and Windows Hello face cameras; this PC has neither.'}
        @{Svc='SensrSvc';Name='Sensor monitoring - no sensors';Need=($known -and -not $Classes.ContainsKey('Sensor'));Suggest='Your call';Why='Reads light and motion sensors (auto-brightness, rotation); this PC reports none.'}
        @{Svc='lfsvc';Name='Geolocation service - location is turned off';Need=$locationOff;Suggest='Your call';Why='Gives apps your location, but location is turned off in Windows settings.'}
        @{Svc='WMPNetworkSvc';Name='Windows Media Player network sharing';Need=$true;Suggest='Your call';Why='Shares your Windows Media Player library with other devices on the network - rarely used.'}
        @{Svc='RemoteRegistry';Name='Remote Registry';Need=$false;Suggest='Your call';Why='Lets other computers on the network change this PC''s settings.'}
        @{Svc='MapsBroker';Name='Downloaded Maps Manager';Need=$true;Suggest='Your call';Why='Keeps offline maps for the Maps app up to date. Starts with Windows even if you never use offline maps.'}
    )
    $out=@()
    foreach($c in $catalog){
        $path='SYSTEM\CurrentControlSet\Services\'+$c.Svc
        $start=$null; try{ $k=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($path); if($null -eq $k){ continue }; try{ $start=$k.GetValue('Start',$null) }finally{ $k.Close() } }catch{ continue }
        $id='Svc'+$c.Svc
        $tw=@{Id=$id;Name=$c.Name;Scope='Machine';Suggest=$c.Suggest;When='Next restart (it keeps running until then)';Why=($c.Why+' Nothing is removed; Undo puts it back.');Values=@(@{Path=$path;Name='Start';Value=3})}
        # Offered while it starts with Windows (Automatic) and Windows has its own rule for starting it when it's needed (Q-148).
        # What YUMRAM changed stays listed until it's undone, whatever hardware is found; the name then claims nothing about that.
        $itself=Test-YumServiceStartsItself -Service $c.Svc
        if(Test-YumBloatTweakUndoable -Tweak $tw){
            if(-not $c.Need){ $tw.Name=($c.Name -replace ' - .*$','') }
            if([int]$start -eq 3 -and -not $itself){
                $tw.Stuck=$true; $tw.Suggest='Press Undo'; $tw.Name=($c.Name -replace ' - .*$','')
                $tw.Why=$(if($c.Svc -eq 'Spooler'){'An earlier version of YUMRAM set the print service to start only when needed. This Windows doesn''t start it by itself, so printing, saving as PDF and adding a printer may not work. Press "Undo", then restart the PC.'}else{'An earlier version of YUMRAM set this service to start only when needed. This Windows doesn''t start it by itself, so what needs it may not work. Press "Undo", then restart the PC.'})
            }
            $out+=$tw
        }
        elseif($c.Need -and [int]$start -eq 2 -and $itself){ $out+=$tw }
    }
    return $out
}
function Get-YumIdleProcesses {
    # Programs (grouped by name) with no window, running 30+ minutes, under 0.1 % CPU on average, 15 MB+ memory.
    param([int]$MinMinutes=30,[double]$MaxCpuPct=0.1,[int]$MinMB=15)
    $now=Get-Date; $groups=@{}
    $skip='^(?i)(svchost|msedgewebview2|runtimebroker|dllhost|conhost|taskhostw|backgroundtaskhost|searchhost|ctfmon|sihost|smartscreen|securityhealth\w*|msmpeng|nissrv|powershell|pwsh|yumram\w*|claude)$'
    foreach($p in @(Get-Process -ErrorAction SilentlyContinue)){
        try{
            if($p.Id -le 4 -or $p.ProcessName -match $skip){ continue }
            $path=[string][YumRamProcActivity]::ImagePath($p.Id); if(-not $path -or $path.StartsWith($env:windir,[StringComparison]::OrdinalIgnoreCase)){ continue }
            $n=$p.ProcessName.ToLowerInvariant()
            if(-not $groups.ContainsKey($n)){ $groups[$n]=@{Name=$p.ProcessName;Path=$path;Company=$(try{[string][Diagnostics.FileVersionInfo]::GetVersionInfo($path).CompanyName}catch{''});Window=$false;Cpu=0.0;Age=0.0;Bytes=[int64]0;Count=0} }
            $g=$groups[$n]; $g.Count++
            if($p.MainWindowHandle -ne [IntPtr]::Zero){ $g.Window=$true }
            $g.Bytes+=[int64]$p.WorkingSet64; $g.Cpu+=$p.TotalProcessorTime.TotalSeconds; $g.Age=[math]::Max($g.Age,($now-$p.StartTime).TotalSeconds)
        }catch{}
    }
    $out=@()
    foreach($g in $groups.Values){
        if($g.Window -or $g.Age -lt $MinMinutes*60){ continue }
        $pct=100*$g.Cpu/[math]::Max(1,$g.Age); $mb=[math]::Round($g.Bytes/1MB)
        if($pct -ge $MaxCpuPct -or $mb -lt $MinMB){ continue }
        $label=$g.Name; try{ if(Get-Command Get-YumKnownApp -ErrorAction SilentlyContinue){ $k=Get-YumKnownApp -Name $g.Name -Path $g.Path -Publisher $g.Company; if($k){ $label=$k.Label } } }catch{}
        $out+=[pscustomobject]@{Name=$g.Name;Label=$label;Path=$g.Path;Company=$g.Company;MB=$mb;CpuPct=[math]::Round($pct,3);Hours=[math]::Round($g.Age/3600,1);Processes=$g.Count}
    }
    return @($out | Sort-Object MB -Descending)
}