import subprocess, pathlib, hashlib, json, base64, re
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives import hashes, serialization
from pathlib import Path
def build(name):
    subprocess.check_call(['clients/android/gradlew','-p','clients/android','assembleDebug'])
    data=Path('clients/android/app/build/outputs/apk/debug/app-debug.apk').read_bytes()
    Path(name).write_bytes(data)
    return hashlib.sha256(data).hexdigest()
def b64(b):return base64.b64encode(b).decode()
key=ec.generate_private_key(ec.SECP256R1())
pub=b64(key.public_key().public_bytes(serialization.Encoding.DER,serialization.PublicFormat.SubjectPublicKeyInfo))
main=Path('clients/android/app/src/main')
updater=main/'java/app/focuscore/planner/Updates.kt'
text=updater.read_text()
text=re.sub('MFkwEwYH[^"]+',pub,text)
text=text.replace('https://github.com/vikas-kukreti/camber-app/releases','http://127.0.0.1:8351')
text=text.replace('javax.net.ssl.HttpsURLConnection','java.net.HttpURLConnection').replace('HttpsURLConnection','HttpURLConnection')
text=text.replace('app.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE == 0', 'app.packageName.endsWith(".preview")')
updater.write_text(text)
manifest=main/'AndroidManifest.xml'
manifest.write_text(manifest.read_text().replace('<application ', '<application android:usesCleartextTraffic="true" '))
build('app-debug.apk')
gradle=main.parent.parent/'build.gradle'
original=gradle.read_text()
for n in (78,79):
    ver=f'0.10.{n-35}'
    gradle.write_text(original.replace('versionCode 77',f'versionCode {n}').replace('0.10.42',ver))
    digest=build(f'{ver}.apk')
    def feed(build=n,sha=digest):
        payload=json.dumps(dict(version=ver,build=build,android=sha)).encode()
        return json.dumps(dict(payload=b64(payload),signature=b64(key.sign(payload,ec.ECDSA(hashes.SHA256())))))
    Path(f'{n}.json').write_text(feed())
    if n==78:
        Path('current.json').write_text(feed(77))
        Path('wrongbuild.json').write_text(feed(80))
        Path('wronghash.json').write_text(feed(78,'0'*64))
        broken=json.loads(feed())
        broken['payload']=json.loads(feed(81))['payload']
        Path('tampered.json').write_text(json.dumps(broken))
