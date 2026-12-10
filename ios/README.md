# Zenith para iPhone

SwiftUI, iOS 17 o superior, Swift 6 y `supabase-swift` 2.55.8. El mes local permite agregar, editar y borrar transacciones y editar asignaciones existentes. La app guarda la sesión en Keychain y muestra los importes en USD con el valor almacenado.

La carga rápida llama a `https://zenith-budget.vercel.app/api/parse-transaction` con la sesión de Supabase y la fecha local. El servidor debe tener `GEMINI_API_KEY` configurada. La propuesta aparece en una pantalla editable y se guarda al pulsar **Save**.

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

### Carga rápida y asignaciones

En un presupuesto de prueba compartido con la web:

1. En **Add transaction**, escribí `prueba 0.01` y tocá **Review**. Verificá que la web todavía no muestre la transacción. Elegí una subcategoría existente, confirmá el importe y la nota, tocá **Save** y recargá la web. Debe aparecer una sola vez.
2. Anotá el importe de una asignación incluida en **Expenses**. En iOS, expandí la categoría, tocá la asignación y aumentala $0.01. **Remaining to allocate** debe bajar $0.01 en la app y en la web al recargar.
3. Hacé un POST a `/api/parse-transaction` sin el encabezado `Authorization`. Debe responder HTTP 401.
4. Borrá la transacción de prueba y restaurá el importe original de la asignación. Recargá la web para verificar que ambos cambios se revirtieron.
