# JNI: libclash.so exports Java_com_example_clash_Native_*, the names must stay as they are
-keep class com.example.clash.Native { *; }
-keepclasseswithmembernames class * { native <methods>; }

# no source file names / line numbers in stack traces
-renamesourcefileattribute ""
-keepattributes !SourceFile,!LineNumberTable

# kotlin null-check helpers are not needed at runtime
-assumenosideeffects class kotlin.jvm.internal.Intrinsics {
    static void checkNotNull(java.lang.Object);
    static void checkNotNull(java.lang.Object, java.lang.String);
    static void checkNotNullParameter(java.lang.Object, java.lang.String);
    static void checkNotNullExpressionValue(java.lang.Object, java.lang.String);
    static void checkParameterIsNotNull(java.lang.Object, java.lang.String);
    static void checkExpressionValueIsNotNull(java.lang.Object, java.lang.String);
}
