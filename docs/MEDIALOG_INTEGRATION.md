# Интеграция с Medialog 7

## Текущая модель интеграции

Приложение не открывает соединение с SQL Server и не выполняет SQL-запросы. Внешняя система запускает EXE, передавая ему ID пациента и папку обмена. После сохранения в каталоге появляется один файл `medialog_photo.xml`. Отдельный BMP на диск не записывается: данные BMP включаются в XML в нескольких текстовых представлениях для сравнительного эксперимента.

Дальнейшее чтение XML и импорт записи в Medialog выполняются отдельным механизмом. Совместимость каждого представления payload с импортёром установленной версии Medialog проверяется экспериментально.

## Аргументы командной строки

Приложение ожидает ровно два аргумента:

| Позиция | Имя | Требование |
|---|---|---|
| 1 | `PATIENTS_ID` | Только цифры, положительное целое число |
| 2 | `OUTPUT_DIRECTORY` | Непустой путь к каталогу |

Без аргументов запускается автономный режим. При повторной съёмке `medialog_photo.xml` перезаписывается.

## Формат XML

Пример структуры (payload сокращён для иллюстрации):

```xml
<?xml version="1.0" encoding="UTF-8"?>
<RootData>
  <DATA_PATIENT_PHOTO>
    <record>
      <PATIENTS_ID>12345</PATIENTS_ID>
      <data_image>Qk0...</data_image>
      <data_image_base64>Qk0...</data_image_base64>
      <data_image_hex>424D...</data_image_hex>
      <data_image_byte>66,77,...</data_image_byte>
      <data_image_binary>0100001001001101...</data_image_binary>
      <data_image_bmp_hex>424D...</data_image_bmp_hex>
      <data_image_bmp_byte>66,77,...</data_image_bmp_byte>
      <image_width>720</image_width>
      <image_height>960</image_height>
      <image_format>BMP</image_format>
      <image_mime_type>image/bmp</image_mime_type>
      <image_size_bytes>2073654</image_size_bytes>
      <image_bits_per_pixel>24</image_bits_per_pixel>
      <image_color_planes>1</image_color_planes>
      <image_compression>BI_RGB</image_compression>
      <image_compression_code>0</image_compression_code>
      <image_pixel_offset>54</image_pixel_offset>
      <image_dib_header_size>40</image_dib_header_size>
      <image_row_stride>2160</image_row_stride>
      <image_data_size>2073600</image_data_size>
      <image_file_size>2073654</image_file_size>
      <image_orientation>bottom-up</image_orientation>
      <image_x_pixels_per_meter>0</image_x_pixels_per_meter>
      <image_y_pixels_per_meter>0</image_y_pixels_per_meter>
    </record>
  </DATA_PATIENT_PHOTO>
</RootData>
```

### Представления изображения

Все представления формируются из одного и того же массива BMP-байтов:

- `data_image` — основное представление изображения, Base64.
- `data_image_base64` — Base64 от полного BMP-файла.
- `data_image_hex` и `data_image_bmp_hex` — HEX, два символа на каждый BMP-байт, без разделителей.
- `data_image_byte` и `data_image_bmp_byte` — десятичные значения байтов от 0 до 255, разделённые запятыми.
- `data_image_binary` — двоичная текстовая запись: ровно 8 символов 0 или 1 на каждый исходный байт, без разделителей.

XML 1.0 не допускает произвольные бинарные байты в текстовом узле. Поэтому все перечисленные варианты являются текстовыми представлениями, а не физическим бинарным содержимым. Base64, HEX, десятичный список и двоичная строка не становятся исходным BLOB автоматически: это зависит от преобразований, которые выполняет импортёр. Двоичное представление особенно объёмное: оно занимает 8 символов на каждый байт изображения.

### Параметры изображения

| Элемент | Содержимое |
|---|---|
| `image_width` | Ширина в пикселях, из BMP-заголовка |
| `image_height` | Высота в пикселях, абсолютное значение знаковой высоты BMP |
| `image_format` | Формат файла, `BMP` |
| `image_mime_type` | MIME-тип, `image/bmp` |
| `image_size_bytes` | Полный размер BMP в байтах |
| `image_bits_per_pixel` | Глубина цвета |
| `image_color_planes` | Число плоскостей цвета |
| `image_compression` | Название метода сжатия, `BI_RGB` |
| `image_compression_code` | Числовой код сжатия |
| `image_pixel_offset` | Смещение пиксельных данных от начала файла |
| `image_dib_header_size` | Размер DIB-заголовка |
| `image_row_stride` | Размер строки с учётом выравнивания |
| `image_data_size` | Размер пиксельных данных |
| `image_file_size` | Полный размер BMP-файла |
| `image_orientation` | Порядок строк: bottom-up или top-down |
| `image_x_pixels_per_meter`, `image_y_pixels_per_meter` | Разрешение из BMP-заголовка |

Значения вычисляются из фактических BMP-байтов. Отдельные служебные поля SQL-таблицы в XML не добавляются.

## Что уже подтверждено

- Приложение формирует BMP 24-bit BI_RGB с BITMAPINFOHEADER размером 40 байт.
- BMP проверяется на сигнатуру `BM`, размеры, смещение пикселей и согласованность размеров данных.
- Все текстовые представления строятся из одного массива BMP-байтов.
- Автотесты проверяют соответствие Base64, HEX, десятичного и двоичного представлений исходным байтам.
- XML записывается в UTF-8.
- Результат сохранения приложения — один файл `medialog_photo.xml`.

## Эксперимент с TBlobField.SetAsString

По дизассемблированию импортёра значение узла XML передаётся как строка, а затем для BLOB используется `TBlobField.SetAsString`. Это означает, что BLOB получает байты итоговой `AnsiString`, а не поток BMP.

Для проверки промежуточного преобразования добавлен диагностический генератор:

```powershell
dart run scripts/generate_ansi_probe.dart 12345 "C:\Medialog\Exchange"
```

Он создаёт `medialog_photo.xml` с единственным payload-узлом `data_image`. Внутри находятся XML numeric character references для допустимых в XML 1.0 значений: `09`, `0A`, `0D` и весь диапазон `20..FF`. После разбора XML импортёр должен передать полученную строку в `SetAsString`.

Это диагностическая запись, а не фотография. Импортировать её следует только в тестовую базу. Ожидаемая длина BLOB при однобайтовом сохранении всех символов — **227 байт**. Первые байты должны быть `09 0A 0D 20 21 22...`. Если длина отличается или байты в диапазоне `80..FF` изменились, значит преобразование Unicode в `AnsiString` зависит от кодовой страницы и не сохраняет исходные значения.

Проверка после импорта:

```sql
SELECT
    DATA1_ID,
    PATIENTS_ID,
    DATALENGTH(PHOTO_BLOB) AS PHOTO_BLOB_SIZE,
    SUBSTRING(PHOTO_BLOB, 1, 32) AS PHOTO_BLOB_PREFIX,
    SUBSTRING(PHOTO_BLOB, 97, 32) AS PHOTO_BLOB_HIGH_BYTES
FROM DATA_PATIENT_PHOTO
ORDER BY DATA1_ID DESC;
```

**Принципиальное ограничение:** XML 1.0 запрещает NUL и большинство управляющих символов `00..1F`. Поэтому даже если пробник подтвердит точное сохранение всех 227 допустимых значений, он не докажет возможность передать произвольный BMP этим способом. В частности, BMP содержит запрещённые XML символы. Этот тест отвечает на более узкий вопрос: как XML-парсер и преобразование в `AnsiString` обрабатывают допустимый диапазон.

## Ограничения

- Приложение не подключается к SQL Server и не подтверждает появление записи в базе.
- Успешное сообщение означает только то, что XML-файл сохранён.
- Не экспериментируйте на единственной копии рабочей базы.
- Не передавайте реальные медицинские данные в публичные репозитории и сторонние тестовые сервисы.
