# Generated `--deliver` configs call `:public_key` (CA certs for HTTPS). Mix
# prunes OTP apps mob_new itself doesn't depend on from the code path, so load
# it for the tests that evaluate those configs.
Mix.ensure_application!(:public_key)
# :android_jvm runs the generated Android app's JVM unit tests through Gradle
# (minutes, needs an Android SDK); CI runs it in its own job.
ExUnit.start(exclude: [:android_jvm])
