allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

// Flutter looks for what comes out of this in the build folder of the app.
val outside: Directory = rootProject.layout.projectDirectory.dir("../build")
rootProject.layout.buildDirectory.value(outside)
subprojects {
    layout.buildDirectory.value(outside.dir(name))
}
