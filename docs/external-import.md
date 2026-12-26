# 外部漫画导入协议（External Comic Import v1）

其它 App（如本文件第 5 节的 "ComicDrop"）可以把**元数据 + 章节/页面目录**交给 JHenTai / EhViewer，
由阅读器落盘到自己的本地图库。导入不经过 E-Hentai 网络，也不需要共享存储权限。

## 1. 磁盘格式：不压缩的文件夹（ComicInfo.xml）

外部漫画在磁盘上**是普通文件夹，不打 zip**，沿用 ComicRack / CBZ 的 ComicInfo.xml 约定：

```
<漫画目录>/
  ComicInfo.xml
  00000001.webp
  00000002.webp
  ...
  thumb.webp          # 可选，第一张 = 封面
```

ComicInfo.xml 样例（E-Hentai 转出来的样本就是这样）：

```xml
<ComicInfo>
  <Series>[Marialite (fuka)] Seigi no Mikata o Otosu Houhou 2 [Chinese]</Series>
  <AlternateSeries>[Marialite (ふーか)] 正義の味方を堕とす方法 2 [中国翻訳]</AlternateSeries>
  <Writer>marialite</Writer>
  <Penciller>fuka</Penciller>
  <Genre>m:gender change, f:big breasts, f:corruption, ...</Genre>
  <Web>https://exhentai.org/g/3201267/5267388b3e</Web>
  <PageCount>31</PageCount>
  <LanguageISO>zh</LanguageISO>
  <CommunityRating>2.6</CommunityRating>
</ComicInfo>
```

- 页面文件按自然序排序即阅读顺序；`thumb.webp` 是封面，**不计入页面**。
- 标题优先取 `<Series>`，缺省用 `<AlternateSeries>`，再缺省用目录名。
- 导入方式：外部 app 把整个目录放进阅读器能读到的位置（JHenTai：`extraGalleryScanPath` 里的目录，
  默认 `<visibleDir>/local_gallery`），或在清单里用 `folder` 字段指向该目录，由阅读器复制进去。
- 不需要 `manifest.json`：一个带 `ComicInfo.xml` 的文件夹本身就是一部漫画。
- **手机上的公共库目录**：`/sdcard/ComicLibrary/<漫画目录>/`。任何 app 往里放/改漫画，JHenTai 和 EhViewer
  都直接读它（不复制）：JHenTai 把它加入「本地图库」扫描路径，EhViewer 侧边栏「本地库」列出这些目录。

## 2. 清单（manifest）格式（可选）

UTF-8 JSON，一个对象：

```json
{
  "version": 1,
  "comic": {
    "id": "com.example.comicdrop:my-series-001",
    "title": "标题",
    "japaneseTitle": "",
    "author": "作者",
    "tags": ["full color", "chinese"],
    "language": "zh",
    "rating": 4.5,
    "cover": "content://com.example.comicdrop.provider/cover/001.jpg",
    "chapters": [
      {
        "title": "第 1 话",
        "pages": [
          "content://com.example.comicdrop.provider/page/001.jpg",
          "content://com.example.comicdrop.provider/page/002.jpg"
        ]
      }
    ]
  }
}
```

- `id` 可选，重复导入同一 id 视为覆盖更新（同一个文件夹）。
- `cover` 可选；`pages` 的顺序即阅读顺序，**每一项必须是可读的 URI**：
  `content://`（推荐，需要给目标 App 授权 `FLAG_GRANT_READ_URI_PERMISSION`）、
  `file://` 或绝对路径（同一 App 内可直接读时）。
- 没有 `chapters` 时允许直接用 `comic.pages`（单话）。
- 未知字段忽略；`version` 不匹配时拒绝。

## 3. 投递方式

### 2.1 首选：ACTION_VIEW + content URI + 专用 MIME

发送方：

```kotlin
val intent = Intent(Intent.ACTION_VIEW).apply {
    setDataAndType(manifestUri, "application/vnd.jhentai.comic+json") // EhViewer 用 application/vnd.ehviewer.comic+json
    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    clipData = ClipData.newRawUri("", manifestUri) // 让 URI 权限一起传过去
    putExtra("pages_uris", pages) // 可选：页面 URI 的授权列表（或把它们放进 clipData）
}
startActivity(intent)
```

接收方在 `MainActivity` 注册：

```xml
<intent-filter>
    <action android:name="android.intent.action.VIEW" />
    <category android:name="android.intent.category.DEFAULT" />
    <data android:mimeType="application/vnd.jhentai.comic+json" />
</intent-filter>
```

无法把 page URI 列表一起授权时，接收方只能用 `manifest` 里的 URI 去 `contentResolver.openInputStream`；
此时发送方需要把页面 URI 放进 `clipData`（`ClipData.newUri` 逐个 addItem）并加 `FLAG_GRANT_READ_URI_PERMISSION`。

### 2.2 备选：ACTION_SEND（小清单内联 JSON）

```
action = android.intent.action.SEND
type   = text/plain
EXTRA_TEXT = manifest 的 JSON 字符串
```
仅用于清单很小（没有图片 URI）的情况；页面仍然要能通过 URI 访问。

## 4. 接收方的落盘规则

- JHenTai：`<visibleDir>/local_gallery/<安全化的标题>/`，按顺序重命名 `0001.jpg`、`0002.jpg`…；
  同时写入 `external_comic.json`（原始清单，便于以后展示元数据）；随后刷新 `LocalGalleryService`，
  条目即出现在「本地图库」。
- EhViewer：`<filesDir>/external_import/<id或标题>/`，写入 `manifest.json` 和复制后的页面。

图片返回格式保持原样（jpg/png/webp 由扩展名或 Content-Type 判断），不做转码，避免二次压缩。

## 5. 安全

- 只接受 `content://`/`file://`/绝对路径，拒绝 `http(s)://`（防止 SSRF / 慢速下载）。
- 目标路径用标题的 SHA-1 或白名单字符做目录名，禁止 `..`、`/`、`\`。
- 每个 URI 复制时限制单文件大小（如 50 MB）和总页数（如 2000）。
- 覆盖同一 `id` 时先复制到临时目录再原子改名，避免半成品目录。

## 6. 外部导入 App 预研：ComicDrop

**目标**：在手机/电视上把本地目录、ZIP/CBZ 的漫画批量“投”进 JHenTai / EhViewer。

- 平台：Android 8+，Kotlin + SAF（`ACTION_OPEN_DOCUMENT_TREE` 选目录），无需存储权限。
- 处理流程：
  1. 用户选一个树形目录 → 扫描子目录，每个子目录（或 CBZ）视为一部漫画；
     章节 = 二级目录，页面 = 目录内图片（自然排序）。
  2. 生成封面（第一页缩略图，或目录里的 cover.*）。
  3. 元数据从 `meta.json` 读取，否则用文件夹名当标题；用户可在列表里编辑 tag/作者。
  4. 通过本协议把清单 URL 交给 JHenTai / EhViewer（系统选择器，或包名直投）。
  5. 记录已导入 `id` 表，支持“增量同步”：新章节只追加。
- 关键点：
  - 自己实现 `ContentProvider`（`com.example.comicdrop.provider`）暴露 manifest/pages。
  - 页面 URI 以 `ClipData` 授权给目标 App，`FLAG_GRANT_READ_URI_PERMISSION`。
  - 大批量导入：清单一次投递（可能几千个 URI），接收方复制期间显示进度（写入 `<dir>/.importing` 标记）。
  - 电视端：ComicDrop 提供遥控器可操作的界面（本仓库已有的 D-pad 经验可直接复用）。
