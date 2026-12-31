# JNI exports bind by name (Java_fr_natchofin_app_libass_*); keep the names stable.
-keepclasseswithmembernames class fr.natchofin.app.libass.* {
    native <methods>;
}
