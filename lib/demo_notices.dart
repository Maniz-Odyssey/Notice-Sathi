import 'services/notice_engine.dart';

const demoOriginal = NoticeDraft(
  'Demo · Bachelor First Year Exam Registration',
  ['Submit student ID'],
  event: 'TU Bachelor First Year · २०८१',
  action: 'Submit the exam registration form.',
  deadline: '१२ मंसिर',
  deadlineLine: 'फाराम बुझाउने अन्तिम मिति १२ मंसिर हो।',
  sourceText: 'फाराम बुझाउने अन्तिम मिति १२ मंसिर हो। विद्यार्थी परिचयपत्र बुझाउनुहोस्।',
  submission: 'Campus examination office',
  demo: true,
);
const demoUpdated = NoticeDraft(
  'Demo · Bachelor First Year Exam Registration',
  ['Submit student ID', 'Submit payment receipt'],
  event: 'TU Bachelor First Year · २०८१',
  action: 'Submit the exam registration form.',
  deadline: '१५ मंसिर',
  deadlineLine: 'फाराम बुझाउने अन्तिम मिति १५ मंसिरसम्म थप गरिएको छ।',
  sourceText: 'फाराम बुझाउने अन्तिम मिति १५ मंसिरसम्म थप गरिएको छ। विद्यार्थी परिचयपत्र र भुक्तानी रसिद बुझाउनुहोस्।',
  submission: 'Campus examination office',
  demo: true,
);
const demoMismatch = NoticeDraft(
  'Demo · Master’s Physics Entrance Exam',
  ['Submit entrance application'],
  event: 'TU MSc Physics · २०८१',
  deadline: '२० मंसिर',
  demo: true,
);

NoticeRevision demoRevision(NoticeDraft previous, {required bool mismatch}) =>
    NoticeRevision(
      previous,
      mismatch ? demoMismatch : demoUpdated,
      sameEvent: !mismatch,
      hasEvidence: !mismatch,
      evidence: mismatch ? null : demoUpdated.deadlineLine,
    );
