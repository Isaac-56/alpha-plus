import 'package:flutter/material.dart';

import 'driver_policy_content.dart';

/// A bundled, offline reader. Pushing this route leaves the registration form
/// and its acceptance checkbox untouched underneath it.
class LegalDocumentScreen extends StatelessWidget {
  const LegalDocumentScreen({required this.document, super.key});

  final DriverPolicyDocument document;

  @override
  Widget build(BuildContext context) {
    final paragraphs = DriverPolicyContent.paragraphs(document);
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: colors.surface,
      appBar: AppBar(
        backgroundColor: colors.surface,
        foregroundColor: colors.onSurface,
        surfaceTintColor: Colors.transparent,
        title: Text(DriverPolicyContent.title(document), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
      ),
      bottomNavigationBar: SafeArea(
        child: TextButton(
          key: const Key('closeLegalDetails'),
          onPressed: () => Navigator.of(context).maybePop(),
          child: const Text('Done'),
        ),
      ),
      body: SafeArea(
        top: false,
        child: SelectionArea(
          child: Scrollbar(
            child: ListView.builder(
              key: PageStorageKey<String>('legal-${document.name}'),
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 48),
              itemCount: paragraphs.length,
              itemBuilder: (context, index) {
                final paragraphIndex = index;
                final paragraph = paragraphs[paragraphIndex];
                final isTitle = paragraphIndex == 0;
                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: SizedBox(
                      width: double.infinity,
                      child: Padding(
                        padding: EdgeInsets.only(top: paragraph.heading && !isTitle ? 16 : 0, bottom: isTitle ? 24 : 16),
                        child: Text(
                          paragraph.text,
                          style: TextStyle(
                            fontFamily: 'Roboto',
                            fontSize: isTitle ? 28 : paragraph.heading ? 21 : 17,
                            fontWeight: paragraph.heading ? FontWeight.w700 : FontWeight.w400,
                            height: paragraph.heading ? 1.35 : 1.65,
                            color: colors.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class LegalDocumentLinks extends StatelessWidget {
  const LegalDocumentLinks({super.key});

  @override
  Widget build(BuildContext context) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 4,
    children: DriverPolicyDocument.values.map((document) => TextButton(
      key: ValueKey('read-driver-${document.name}'),
      onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute<void>(
        builder: (_) => LegalDocumentScreen(document: document),
      )),
      child: Text(DriverPolicyContent.title(document), style: const TextStyle(decoration: TextDecoration.underline, fontWeight: FontWeight.w600)),
    )).toList(growable: false),
  );
}
