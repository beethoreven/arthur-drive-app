import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../widgets/common.dart';

/// 登入：跟網頁的登入畫面同樣的說明。
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  bool _busy = false;
  String? _error;

  Future<void> _signIn() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final problem = await AppScope.of(context, listen: false).signIn();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = (problem == null || problem.isEmpty) ? null : problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    final viaLink = state.lockedForLink;
    final notes = viaLink
        ? const ['可以用任何 Google 帳號登入。', '擁有者看得到哪些帳號打開過這個連結。', '登入後只看得到這個連結裡的東西。']
        : const ['請確認登入的是對方分享時填的那個信箱。', '只有擁有者分享過的 Google 帳號才能登入。', '拿到的是公開連結的話，直接打開那個連結就好，不用登入。'];
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.asset('assets/icon.png', width: 96, height: 96),
                  const SizedBox(height: 16),
                  Text('阿舍雲', style: theme.textTheme.headlineMedium),
                  const SizedBox(height: 8),
                  Text(viaLink ? '這個連結要登入才能看。' : '請登入以檢視你收到分享的檔案。', textAlign: TextAlign.center),
                  if (state.lockedMessage != null) ...[
                    const SizedBox(height: 8),
                    Text(state.lockedMessage!, style: TextStyle(color: theme.colorScheme.error)),
                  ],
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: _busy ? null : _signIn,
                    icon: _busy
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.login),
                    label: const Text('用 Google 帳號登入'),
                  ),
                  if (_busy && !(Platform.isAndroid || Platform.isIOS)) ...[
                    const SizedBox(height: 12),
                    const Text('請在瀏覽器裡選帳號並完成登入。', textAlign: TextAlign.center),
                    TextButton(
                      onPressed: () => AppScope.of(context, listen: false).cancelSignIn(),
                      child: const Text('取消（換帳號或重來）'),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: TextStyle(color: theme.colorScheme.error), textAlign: TextAlign.center),
                  ],
                  const SizedBox(height: 24),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [for (final note in notes) Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Text('・$note'))],
                    ),
                  ),
                  if (viaLink) ...[
                    const SizedBox(height: 12),
                    TextButton(onPressed: state.leaveLink, child: const Text('不看這個連結，回到我的帳號')),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
