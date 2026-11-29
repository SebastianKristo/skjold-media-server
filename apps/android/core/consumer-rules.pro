# kotlinx.serialization keeps generated serializers
-keepattributes *Annotation*, InnerClasses
-keepclassmembers @kotlinx.serialization.Serializable class no.skjold.core.** {
    *** Companion;
    kotlinx.serialization.KSerializer serializer(...);
}
-keep class no.skjold.core.api.SkjoldApi { *; }
