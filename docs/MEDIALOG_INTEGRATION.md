# Интеграция с Medialog 7

## Текущая модель интеграции

Приложение не открывает соединение с SQL Server и не выполняет SQL-запросы. Внешняя система запускает EXE, передавая ему ID пациента и папку обмена. После сохранения в каталоге появляется один файл `medialog_photo.xml`. Отдельный BMP на диск не записывается: данные BMP включаются в XML в трёх текстовых представлениях для сравнительного эксперимента.

Дальнейшее чтение XML и импорт записи в Medialog выполняются отдельным механизмом. Совместимость каждого из вариантов payload с импортёром установленной версии Medialog проверяется экспериментально.

## Аргументы командной строки

Приложение ожидает ровно два аргумента:

| Позиция | Имя | Требование |
|---|---|---|
| 1 | `PATIENTS_ID` | Только цифры, положительное целое число |
| 2 | `OUTPUT_DIRECTORY` | Непустой путь к каталогу |

Без аргументов запускается автономный режим. При повторной съёмке `medialog_photo.xml` перезаписывается.

## Формат XML

Пример структуры (сокращённые payload показаны только для иллюстрации):

```xml
<?xml version="1.0" encoding="UTF-8"?>
<RootData>
  <DATA_PATIENT_PHOTO>
    <record>
      <PATIENTS_ID>12345</PATIENTS_ID>
      <data_image_base64>Qk0...</data_image_base64>
      <data_image_bmp_hex>424D...</data_image_bmp_hex>
      <data_image_bmp_byte>66,77,...</data_image_bmp_byte>
      <image_width>720</image_width>
      <image_height>960</image_height>
      <image_bits_per_pixel>24</image_bits_per_pixel>
      <image_color_planes>1</image_color_planes>
      <image_compression>BI_RGB</image_compression>
      <image_compression_code>0</image_compression_code>
      <image_pixel_offset>54</image_pixel_offset>
      <image_dib_header_size>40</image_dib_header_size>
      <image_row_stride>2160</image_row_stride>
      <image_data_size>2073600</image_data_size>
      <image_file_size>2073654</image_file_size>
      <image_format>BMP</image_format>
      <image_mime_type>image/bmp</image_mime_type>
      <image_orientation>bottom-up</image_orientation>
      <image_x_pixels_per_meter>0</image_x_pixels_per_meter>
      <image_y_pixels_per_meter>0</image_y_pixels_per_meter>
    </record>
  </DATA_PATIENT_PHOTO>
</RootData>
```

### Представления изображения

- `data_image_base64` — Base64 от полного BMP-файла.
- `data_image_bmp_hex` — два шестнадцатеричных символа на каждый BMP-байт, без разделителей. Начало корректного BMP: `424D`.
- `data_image_bmp_byte` — десятичные значения байтов от 0 до 255, разделённые запятыми. Начало корректного BMP: `66,77`.

**Важно:** XML 1.0 не допускает произвольные бинарные байты в текстовом узле. Поэтому `data_image_bmp_byte` является текстовой последовательностью чисел, а не физическими бинарными байтами. Ни hex, ни decimal list сами по себе не становятся BLOB-данными после XML-парсинга. Эти три варианта добавлены, чтобы экспериментально выяснить, какой из них и как обрабатывает импортёр.

### Метаданные изображения

| Элемент | Значение |
|---|---|
| `image_width`, `image_height` | Размеры изображения в пикселях |
| `image_bits_per_pixel` | Глубина цвета, для текущего encoder 24 |
| `image_color_planes` | Число плоскостей, 1 |
| `image_compression` | Имя метода сжатия, `BI_RGB` |
| `image_compression_code` | Числовой код сжатия, 0 |
| `image_pixel_offset` | Смещение пиксельных данных от начала файла |
| `image_dib_header_size` | Размер DIB-заголовка |
| `image_row_stride` | Размер одной строки с выравниванием |
| `image_data_size` | Размер пиксельных данных |
| `image_file_size` | Полный размер BMP-файла |
| `image_format`, `image_mime_type` | Формат и MIME-тип |
| `image_orientation` | Порядок строк: bottom-up или top-down |
| `image_x_pixels_per_meter`, `image_y_pixels_per_meter` | Разрешение из BMP-заголовка |

Все значения вычисляются из фактических BMP-байтов, а не задаются отдельно.

## Что уже подтверждено

- Приложение формирует BMP 24-bit BI_RGB с BITMAPINFOHEADER размером 40 байт.
- BMP проверяется на сигнатуру `BM`, размеры, смещение пикселей и согласованность размеров данных.
- Все три текстовых представления формируются из одного и того же массива BMP-байтов.
- Автотесты проверяют обратное восстановление исходных байтов из Base64, hex и десятичного списка.
- XML записывается в UTF-8.
- Результат сохранения приложения — один файл `medialog_photo.xml`.

## Что проверяем в Medialog

Эксперимент должен показать, какой XML-элемент импортёр читает и каким преобразованием заполняет целевое поле. Наличие элемента в XML само по себе не означает, что он будет импортирован в одноимённое поле SQL.

Для проверки BLOB важны длина и первые байты после импорта:
- исходный BMP: длина равна `image_file_size`, начало `0x424D`;
- Base64 ASCII: начало обычно `0x514B` (текст `QK` для Base64 BMP);
- hex ASCII: начало `0x3432` (текст `42`);
- десятичный список ASCII: начало `0x3636` (текст `66`).

Штатный Delphi-путь `TBitmap.SaveToStream` подтверждает, что графический BLOB должен содержать полный BMP-файл. Он не подтверждает, что XML-импортёр автоматически декодирует какое-либо из текстовых представлений.

## Ограничения

- Приложение не подключается к SQL Server и не подтверждает появление записи в базе.
- Успешное сообщение означает только то, что XML-файл сохранён.
- Не экспериментируйте на единственной копии рабочей базы.
- Не передавайте реальные медицинские данные в публичные репозитории и сторонние тестовые сервисы.
