plugins { id("com.android.application") version "8.7.3"; id("org.jetbrains.kotlin.android") version "2.0.21" }
android {
   namespace = "com.follow.clash.service"
   compileSdk = 35
   compileOptions {
      sourceCompatibility = JavaVersion.VERSION_17
      targetCompatibility = JavaVersion.VERSION_17
   }
   defaultConfig { applicationId = "test.fic.builderproof"; minSdk = 29; targetSdk = 35 }
}

kotlin { jvmToolchain(17) }
