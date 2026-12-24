# Flutter's Gradle plugin reads this file for a release build.
#
# Room makes its database by the class's name. Without its constructor every
# release build stopped as it opened: "NoSuchMethodException:
# androidx.work.impl.WorkDatabase_Impl.<init>" (2026-12-24).
-keep class * extends androidx.room.RoomDatabase { <init>(); }
