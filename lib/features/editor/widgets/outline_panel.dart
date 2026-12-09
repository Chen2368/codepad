import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../outline.dart';

/// 编辑器下方的「大纲」面板：列出当前文件的函数与类，点一下跳过去。
class OutlinePanel extends StatelessWidget {
  const OutlinePanel({
    super.key,
    required this.entries,
    required this.onTapEntry,
    required this.onClose,
  });

  final List<OutlineEntry> entries;
  final ValueChanged<OutlineEntry> onTapEntry;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = AppPalette.of(context);

    return Container(
      decoration: BoxDecoration(
        color: palette.panel,
        border: Border(top: BorderSide(color: palette.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            height: 34,
            padding: const EdgeInsets.only(left: 12, right: 4),
            child: Row(
              children: <Widget>[
                Icon(Icons.format_list_bulleted, size: 15, color: palette.accent),
                const SizedBox(width: 6),
                Text(
                  '大纲',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: palette.text,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  entries.isEmpty ? '这个文件里还没认出函数' : '${entries.length} 项',
                  style: TextStyle(fontSize: 11.5, color: palette.textMuted),
                ),
                const Spacer(),
                IconButton(
                  tooltip: '收起大纲',
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                  icon: const Icon(Icons.close, size: 16),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: palette.border),
          Expanded(
            child: entries.isEmpty
                ? Center(
                    child: Text(
                      '写下 def / class（或是 C 的函数），这里就会出现它们的名字',
                      style: TextStyle(fontSize: 12, color: palette.textMuted),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: entries.length,
                    itemBuilder: (BuildContext context, int index) {
                      final OutlineEntry entry = entries[index];
                      return InkWell(
                        onTap: () => onTapEntry(entry),
                        child: Padding(
                          padding: EdgeInsets.only(
                            left: 12 + entry.depth * 16.0,
                            right: 12,
                            top: 6,
                            bottom: 6,
                          ),
                          child: Row(
                            children: <Widget>[
                              Icon(
                                switch (entry.kind) {
                                  OutlineKind.type => Icons.category_outlined,
                                  OutlineKind.method => Icons.functions,
                                  OutlineKind.function => Icons.functions,
                                },
                                size: 15,
                                color: entry.kind == OutlineKind.type
                                    ? palette.warning
                                    : palette.accent,
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  entry.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    fontFamily: 'monospace',
                                    color: palette.text,
                                  ),
                                ),
                              ),
                              if (entry.detail.isNotEmpty) ...<Widget>[
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    entry.detail,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontFamily: 'monospace',
                                      color: palette.textMuted,
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(width: 8),
                              Text(
                                '${entry.line}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: palette.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
