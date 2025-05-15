const levelColors = {
  info: '\x1b[32m',   // green
  warn: '\x1b[33m',   // yellow
  error: '\x1b[31m',  // red
  debug: '\x1b[36m'   // cyan
};

const resetColor = '\x1b[0m';

export function app_log(level, ...args) {
  const color = levelColors[level] || '';
  const timestamp = new Date().toISOString();
  const prefix = `[${timestamp}] ${level.toUpperCase()}:`;

  console.log(`${color}${prefix}${resetColor}`, ...args);
}

