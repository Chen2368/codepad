import 'package:flutter/material.dart';

import '../../../core/text/project_search.dart';
import '../../../core/theme/app_theme.dart';

/// 工程内搜索面板：输入关键字，列出工程里所有命中行，点一条跳到那一行。
class SearchPanel extends StatefulWidget {
  const SearchPanel({
    super.key,
    required this.matches,
    required this.onQueryChanged,
    required this.onTapMatch,
    required this.onClose,
  });

  /// 当前查询的命中（由页面算好传入）。
  final List<ProjectMatch> matches;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<ProjectMatch> onTapMatch;
  final VoidCallback onClose;

  @override
  State<SearchPanel> createState() => _SearchPanelState();
}

class _SearchPanelState extends State<SearchPanel> {
  late final TextEditingController _queryController;

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController();
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = AppPalette.of(context);
    final List<ProjectMatch> matches = widget.matches;
    return Container(
      decoration: BoxDecoration(
        color: palette.panel,
        border: Border(top: BorderSide(color: palette.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(
            height: 40,
            child: Row(
              children: <Widget>[
                const SizedBox(width: 10),
                Icon(Icons.search, size: 16, color: palette.textMuted),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: _queryController,
                    autofocus: true,
                    style: TextStyle(fontSize: 13, color: palette.text),
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      hintText: '在工程里搜什么…',
                      hintStyle: TextStyle(
                        fontSize: 13,
                        color: palette.textMuted,
                      ),
                    ),
                    onChanged: widget.onQueryChanged,
                  ),
                ),
                Text(
                  '${matches.length} 处',
                  style: TextStyle(fontSize: 11, color: palette.textMuted),
                ),
                const SizedBox(width: 6),
                IconButton(
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  tooltip: '收起搜索面板',
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.keyboard_arrow_down),
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
          Divider(height: 1, color: palette.border),
          Expanded(
            child: matches.isEmpty
                ? Center(
                    child: Text(
                      _queryController.text.trim().isEmpty
                          ? '输入关键字，工程里所有文件都会搜'
                          : '没有命中',
                      style: TextStyle(fontSize: 12, color: palette.textMuted),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    itemCount: matches.length,
                    itemBuilder: (BuildContext context, int index) {
                      final ProjectMatch match = matches[index];
                      return InkWell(
                        onTap: () => widget.onTapMatch(match),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 5, 12, 5),
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  match.preview,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTheme.mono(
                                    fontSize: 11.5,
                                    color: palette.text,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${match.path}:${match.line}',
                                style: AppTheme.mono(
                                  fontSize: 10.5,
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