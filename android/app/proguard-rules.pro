# Targeted R8 optimization rules (avoid broad wildcards so R8 can shrink and inline code)

# Repackage obfuscated classes into a single flat package to reduce DEX string overhead
-repackageclasses 'o'

# Allow R8 to optimize and strip debug/verbose Android log calls in release builds
-assumenosideeffects class android.util.Log {
    public static boolean isLoggable(java.lang.String, int);
    public static int v(...);
    public static int d(...);
    public static int i(...);
}

# Preserve entrypoints invoked natively/via AndroidManifest or Flutter MethodChannel
-keep class com.tamilradio.isai.fmradio.MainActivity {
    public void configureFlutterEngine(...);
}

# Preserve audio_service background service & media button receiver components
-keep class com.ryanheise.audioservice.AudioService { <init>(); }
-keep class com.ryanheise.audioservice.MediaButtonReceiver { <init>(); }
