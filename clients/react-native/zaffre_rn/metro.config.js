// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT
//
// Metro for the workspace. npm hoists the workspace's dependencies into
// clients/react-native/node_modules, and Metro bundles files only from its
// watch folders, so the workspace root is added.
const { getDefaultConfig } = require('expo/metro-config');
const path = require('path');

const projectRoot = __dirname;
const workspaceRoot = path.resolve(projectRoot, '..');

const config = getDefaultConfig(projectRoot);

config.watchFolders = [workspaceRoot];
config.resolver.nodeModulesPaths = [path.join(projectRoot, 'node_modules'), path.join(workspaceRoot, 'node_modules')];

module.exports = config;
