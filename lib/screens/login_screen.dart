import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/mnemonic_auth_service.dart';
import 'home_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final MnemonicAuthService _authService = MnemonicAuthService();
  final TextEditingController _phraseController = TextEditingController();

  bool _isCreateMode = false;
  bool _isLoading = false;
  bool _hasConfirmedBackup = false;
  String _generatedPhrase = '';
  String _error = '';

  @override
  void dispose() {
    _phraseController.dispose();
    super.dispose();
  }

  void _switchToCreateMode() {
    setState(() {
      _isCreateMode = true;
      _generatedPhrase = _authService.generateMnemonic();
      _hasConfirmedBackup = false;
      _error = '';
    });
  }

  void _switchToSignInMode() {
    setState(() {
      _isCreateMode = false;
      _error = '';
    });
  }

  Future<void> _handleSubmit() async {
    setState(() {
      _error = '';
    });

    if (_isCreateMode && !_hasConfirmedBackup) {
      setState(() {
        _error = 'Please confirm that you have saved your 12-word phrase.';
      });
      return;
    }

    final phrase = _isCreateMode ? _generatedPhrase : _phraseController.text;
    if (!_isCreateMode && phrase.trim().isEmpty) {
      setState(() {
        _error = 'Enter your 12-word recovery phrase.';
      });
      return;
    }

    setState(() {
      _isLoading = true;
    });

    final String? errorMessage = _isCreateMode
        ? await _authService.createAccountWithMnemonic(phrase)
        : await _authService.signInWithMnemonic(phrase);

    if (!mounted) return;
    setState(() {
      _isLoading = false;
    });

    if (errorMessage == null) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (context) => const HomeScreen()),
      );
    } else {
      setState(() {
        _error = errorMessage;
      });
    }
  }

  Future<void> _copyGeneratedPhrase() async {
    await Clipboard.setData(ClipboardData(text: _generatedPhrase));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('12-word recovery phrase copied to clipboard'),
        backgroundColor: Color(0xFF2563EB),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryTextColor = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF18212F);
    final mutedTextColor = isDark ? const Color(0xFF888888) : const Color(0xFF5A6474);
    final cardBgColor = isDark ? const Color(0xFF121212) : Colors.white;
    final cardBorderColor = isDark ? const Color(0xFF242424) : const Color(0xFFDBE3F1);
    final chipBgColor = isDark ? const Color(0xFF1E1E1E) : const Color(0xFFF8FAFC);
    final chipBorderColor = isDark ? const Color(0xFF2E2E2E) : const Color(0xFFE3E7EE);

    final words = _generatedPhrase.isEmpty ? <String>[] : _generatedPhrase.split(' ');

    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          image: DecorationImage(
            image: AssetImage('assets/background.png'),
            fit: BoxFit.cover,
            opacity: 0.1,
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: cardBgColor,
                    border: Border.all(color: cardBorderColor),
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(
                        color: isDark
                            ? Colors.transparent
                            : const Color(0xFF18212F).withValues(alpha: 0.08),
                        blurRadius: 34,
                        offset: const Offset(0, 14),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(Icons.key_rounded, color: Color(0xFF2563EB), size: 36),
                      const SizedBox(height: 12),
                      Text(
                        _isCreateMode ? 'Create Recovery Phrase' : 'Watchlist Sign In',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          color: primaryTextColor,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _isCreateMode
                            ? 'Save these 12 words safely. They are the only way to access your watchlist on another device.'
                            : 'Enter your 12-word recovery phrase to access your watchlist.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: mutedTextColor, height: 1.4),
                      ),
                      const SizedBox(height: 22),

                      if (_isCreateMode) ...[
                        GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: words.length,
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            crossAxisSpacing: 8,
                            mainAxisSpacing: 8,
                            childAspectRatio: 2.6,
                          ),
                          itemBuilder: (context, index) {
                            return Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              decoration: BoxDecoration(
                                color: chipBgColor,
                                border: Border.all(color: chipBorderColor),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                children: [
                                  Text(
                                    '${index + 1}.',
                                    style: TextStyle(fontSize: 11, color: mutedTextColor),
                                  ),
                                  const SizedBox(width: 4),
                                  Expanded(
                                    child: Text(
                                      words[index],
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: primaryTextColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _isLoading ? null : _copyGeneratedPhrase,
                                icon: const Icon(Icons.copy_rounded, size: 16),
                                label: const Text('Copy Phrase', style: TextStyle(fontSize: 13)),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: primaryTextColor,
                                  side: BorderSide(color: chipBorderColor),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _isLoading ? null : _switchToCreateMode,
                                icon: const Icon(Icons.refresh_rounded, size: 16),
                                label: const Text('Regenerate', style: TextStyle(fontSize: 13)),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: primaryTextColor,
                                  side: BorderSide(color: chipBorderColor),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        InkWell(
                          onTap: () {
                            setState(() {
                              _hasConfirmedBackup = !_hasConfirmedBackup;
                            });
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Row(
                            children: [
                              Checkbox(
                                value: _hasConfirmedBackup,
                                activeColor: const Color(0xFF2563EB),
                                onChanged: (v) {
                                  setState(() {
                                    _hasConfirmedBackup = v ?? false;
                                  });
                                },
                              ),
                              Expanded(
                                child: Text(
                                  'I have saved my 12-word recovery phrase',
                                  style: TextStyle(fontSize: 13, color: primaryTextColor),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else ...[
                        TextField(
                          controller: _phraseController,
                          maxLines: 3,
                          autocorrect: false,
                          enableSuggestions: false,
                          textInputAction: TextInputAction.done,
                          style: TextStyle(color: primaryTextColor, fontSize: 14),
                          decoration: InputDecoration(
                            hintText: 'Enter your 12 words separated by spaces...',
                            hintStyle: TextStyle(
                              color: isDark ? const Color(0xFF475569) : const Color(0xFF94A3B8),
                            ),
                            contentPadding: const EdgeInsets.all(14),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide(color: chipBorderColor),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide(color: chipBorderColor),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.5),
                            ),
                            filled: true,
                            fillColor: chipBgColor,
                          ),
                          onSubmitted: (_) => _handleSubmit(),
                        ),
                      ],

                      if (_error.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: isDark ? const Color(0xFF450A0A).withValues(alpha: 0.4) : const Color(0xFFFFE8E8),
                            border: Border.all(
                              color: isDark ? const Color(0xFF7F1D1D) : const Color(0xFFF0C6C6),
                            ),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            _error,
                            style: TextStyle(
                              color: isDark ? const Color(0xFFFCA5A5) : const Color(0xFFC73535),
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],

                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: _isLoading ? null : _handleSubmit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2563EB),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          elevation: 0,
                        ),
                        child: Text(
                          _isLoading
                              ? 'Loading...'
                              : (_isCreateMode ? 'Create Account & Continue' : 'Sign In'),
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: _isLoading
                            ? null
                            : (_isCreateMode ? _switchToSignInMode : _switchToCreateMode),
                        child: Text(
                          _isCreateMode
                              ? 'Already have a 12-word phrase? Sign In'
                              : 'New here? Generate 12-word phrase',
                          style: const TextStyle(
                            color: Color(0xFF2563EB),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
