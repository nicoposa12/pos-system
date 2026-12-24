<?php

$windowsVersion = (string) env('WINDOWS_APP_VERSION', '1.0.10');
$windowsBuildNumber = (int) env('WINDOWS_BUILD_NUMBER', 11);
$defaultDownloadUrl = "https://github.com/nicoposa12/pos-system/releases/download/v{$windowsVersion}/TindaKo-Setup-v{$windowsVersion}.exe";
$configuredDownloadUrl = env('WINDOWS_DOWNLOAD_URL');

return [
    'windows' => [
        'version' => $windowsVersion,
        'build_number' => $windowsBuildNumber,
        'download_url' => is_string($configuredDownloadUrl) && trim($configuredDownloadUrl) !== ''
            ? trim($configuredDownloadUrl)
            : $defaultDownloadUrl,
        'release_notes' => env(
            'WINDOWS_RELEASE_NOTES',
            'TindaKo v1.0.10 (Build 11) adding Beginning & Ending stock tracking, supplier & customer delivery dates, delivery filters & PDF exports, and per-store branding.'
        ),
        'force_update' => (bool) env('WINDOWS_FORCE_UPDATE', false),
    ],
    'android' => [
        'version' => (string) env('ANDROID_APP_VERSION', '1.0.10'),
        'build_number' => (int) env('ANDROID_BUILD_NUMBER', 11),
    ],
];
