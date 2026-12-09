# Zenith para iPhone

SwiftUI, iOS 17 o superior, Swift 6 y `supabase-swift` 2.55.8. El proyecto y sus dependencias fijadas se compilaron con Xcode 27.2. En el mes local podés agregar, editar y borrar transacciones en un presupuesto existente. La app guarda la sesión en Keychain y muestra los importes en USD con el valor almacenado.

## Verificación local

Desde la raíz del repo, con un simulador iOS instalado. Si usás otro simulador, cambiá el nombre del dispositivo en el comando.

```sh
xcodebuild -project ios/Zenith.xcodeproj -scheme Zenith -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
swift test --package-path ios/Domain
```

Los tests de dominio usan los 15 fixtures de Fase 0 y casos de transacciones manuales derivados de la web. La copia del fixture en el repo corrige el tercer resultado de F14 a `1450`, el saldo que conserva una asignación excluida según la spec y el código web.

## Probar en iPhone

1. En **Authentication → URL Configuration → Redirect URLs** del proyecto Supabase que usa la web, verificá que esté permitida la URL exacta `com.jpmarteleur.zenith://auth/callback`.
2. Abrí `ios/Zenith.xcodeproj`, elegí tu equipo en **Signing & Capabilities** y ejecutá el esquema **Zenith** en tu iPhone.
3. Pedí el enlace con el email de tu cuenta web y abrilo en el mismo iPhone. Zenith debe mostrar el mes actual de tu zona horaria.
4. Compará `Remaining to allocate`, `Remaining to spend` y los importes de las seis categorías con la web en el mismo mes y con USD como formato.
5. Cerrá Zenith desde el selector de apps y volvé a abrirla. El mes debe cargar con la sesión existente.
