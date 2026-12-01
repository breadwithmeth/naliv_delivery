# Room 2.5 keeps the generated class but does not keep its constructor in R8 full mode.
-keepclassmembers,allowoptimization class androidx.work.impl.WorkDatabase_Impl {
    public <init>();
}
