/** How to reach Nuke. The words are supportFace's, the same ones a reader without script is served. */
import React from 'react';
import { usePageTitle } from '../hooks/usePageTitle';
import { supportFace } from '../lib/productFaces';

const Support: React.FC = () => {
  usePageTitle('Support');
  return <div dangerouslySetInnerHTML={{ __html: supportFace().body }} />;
};

export default Support;
