package com.hatv.hatv_phone

import androidx.core.content.FileProvider

/** مزوّد ملفات خاص بتحديث التطبيق (فئة فرعية كي لا يتعارض مع أي FileProvider تضيفه حزمة أخرى). */
class UpdateFileProvider : FileProvider()
