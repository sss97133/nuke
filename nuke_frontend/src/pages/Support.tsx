import React from 'react';
import { Link } from 'react-router-dom';
import { Text } from '../kit';
import { usePageTitle } from '../hooks/usePageTitle';
import './LegalDocument.css';

const SupportMail = () => <a href="mailto:support@nuke.ag">support@nuke.ag</a>;

/** The support address of both iPhone apps and their App Store pages. It quotes the apps' own button names. */
const Support: React.FC = () => {
  usePageTitle('Support');
  return (
    <article className="legal-page">
      <section className="k-section legal-page__body">
        <Text role="entity" as="h1">Support</Text>
        <Text role="body" as="p">For the Nuke app, the L'Officiel St Barth app and nuke.ag.</Text>
        <Text role="body" as="p">Write to <SupportMail />. Say which one you use and what happened.</Text>

        <Text role="entity" as="h2" dense>Get back into your account</Text>
        <Text role="body" as="p">The same account opens both apps.</Text>
        <ul className="list-disc">
          <li><Text role="body">If you signed in with Apple, use the Apple button in the app again. Facebook, Google and GitHub sign-in is on nuke.ag only. None of these has a password to reset.</Text></li>
          <li><Text role="body">If you signed in with an email and a password, choose “Forgot password?” on the <Link to="/login">sign-in page</Link>. Open the link in the email within 24 hours and choose a new password. Then sign in with it in the app.</Text></li>
          <li><Text role="body">If no email comes, write to <SupportMail />.</Text></li>
        </ul>

        <Text role="entity" as="h2" dense>Delete your account</Text>
        <ul className="list-disc">
          <li><Text role="body">In Nuke: open Profile, tap the account button at the top right, then Delete Account.</Text></li>
          <li><Text role="body">In L'Officiel St Barth: open Plans, tap Account at the bottom, then Delete account.</Text></li>
          <li><Text role="body">If you can't get into the app, write to <SupportMail /> from the email address on the account and ask us to delete it.</Text></li>
        </ul>
        <Text role="body" as="p">Deleting your account in one app closes it in both, and it can't be undone. Your name, picture, city and bio are cleared at once and your sign-in is closed within about 15 minutes.</Text>
        <Text role="body" as="p">What you already sent stays: photos, car records and requests. We also keep the email address you signed up with. To ask for something to be removed, write to <SupportMail />.</Text>
        <Text role="body" as="p">If you never signed in, there is no account to delete.</Text>
      </section>
    </article>
  );
};

export default Support;
