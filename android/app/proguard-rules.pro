# Room instantiates WorkManager's generated database through its no-arg constructor.
-keep class androidx.work.impl.WorkDatabase_Impl {
    public <init>();
}

# WorkManager stores this name in its database and calls the constructor via reflection.
-keep class hk.edu.widget.alumniqr.RefreshWorker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}
